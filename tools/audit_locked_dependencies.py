"""Query OSV for exact locked PyPI/Pub packages; never inspect private configuration."""
from __future__ import annotations

import argparse
import hashlib
import json
import re
from datetime import datetime, timezone
from pathlib import Path
from urllib.request import Request, urlopen

import yaml


def locked_packages(root: Path) -> tuple[list[dict], dict[str, str]]:
    packages: dict[tuple[str, str, str], dict] = {}
    hashes = {}
    for relative in ("backend/requirements.lock", "pubspec.lock", "app/pubspec.lock"):
        data = (root / relative).read_bytes()
        hashes[relative] = hashlib.sha256(data).hexdigest()
        if relative.endswith("requirements.lock"):
            entries = []
            for line in data.decode().splitlines():
                if not line.strip() or line.lstrip().startswith("#"):
                    continue
                match = re.fullmatch(r"([A-Za-z0-9_.-]+)==([^\s;]+)", line.strip())
                if not match:
                    raise ValueError("Unrecognized lock entry; cannot claim complete audit")
                entries.append(("PyPI", match[1], match[2]))
        else:
            entries = []
            for name, entry in yaml.safe_load(data)["packages"].items():
                if entry["source"] == "sdk":
                    continue
                if entry["source"] != "hosted":
                    raise ValueError("Non-hosted Dart dependency needs a separate audit")
                entries.append(("Pub", name, entry["version"]))
        for ecosystem, name, version in entries:
            key = (ecosystem, name, version)
            packages.setdefault(key, {"ecosystem": ecosystem, "name": name,
                                      "version": version, "lockfiles": []})["lockfiles"].append(relative)
    return list(packages.values()), hashes


def audit(packages: list[dict]) -> list[dict]:
    findings = []
    for start in range(0, len(packages), 100):
        pending = [(item, None) for item in packages[start:start + 100]]
        while pending:
            queries = []
            for item, token in pending:
                query = {"package": {"name": item["name"], "ecosystem": item["ecosystem"]},
                         "version": item["version"]}
                if token:
                    query["page_token"] = token
                queries.append(query)
            request = Request("https://api.osv.dev/v1/querybatch", method="POST",
                              data=json.dumps({"queries": queries}).encode(),
                              headers={"Content-Type": "application/json"})
            with urlopen(request, timeout=45) as response:
                results = json.load(response)["results"]
            if len(results) != len(pending):
                raise ValueError("Incomplete OSV response")
            next_page = []
            for (item, _), result in zip(pending, results, strict=True):
                for vulnerability in result.get("vulns", []):
                    findings.append({**item, "id": vulnerability["id"],
                                     "url": "https://osv.dev/vulnerability/" + vulnerability["id"]})
                if result.get("next_page_token"):
                    next_page.append((item, result["next_page_token"]))
            pending = next_page
    return findings


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--report", type=Path, required=True)
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[1]
    report = {"checkedAt": datetime.now(timezone.utc).isoformat(), "complete": False,
              "source": "https://google.github.io/osv.dev/post-v1-querybatch/",
              "scope": "Known OSV advisories for exact PyPI/Pub lock entries; excludes SDK/OS/container packages and unknown vulnerabilities"}
    code = 2
    try:
        packages, hashes = locked_packages(root)
        report.update({"lockSha256": hashes, "packages": packages})
        findings = audit(packages)
        report.update({"complete": True, "packageVersionsChecked": len(packages), "findings": findings})
        code = 1 if findings else 0
    except Exception as error:
        # No request contents, environment variables or private paths in diagnostics.
        report["errorType"] = type(error).__name__
    args.report.parent.mkdir(parents=True, exist_ok=True)
    args.report.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    print(json.dumps({"complete": report["complete"], "packages": report.get("packageVersionsChecked"),
                      "findings": len(report.get("findings", [])) if report["complete"] else None,
                      "errorType": report.get("errorType")}))
    return code


if __name__ == "__main__":
    raise SystemExit(main())
