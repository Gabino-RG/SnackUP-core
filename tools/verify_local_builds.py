#!/usr/bin/env python3
"""Record and check local Flutter build provenance; no database or network I/O.

These manifests detect stale/mixed local builds, not authenticity or production
approval. ``record`` belongs after a successful build with the declared flags.
"""
from __future__ import annotations

import argparse
from datetime import datetime, timezone
import hashlib
import importlib.util
import json
from pathlib import Path
import sys
from uuid import uuid4


MANIFEST = "snackup-local-build.json"
PORTALS = {
    "users": {"config": "students_web", "output": "build/web", "origin": "http://localhost:18080",
              "target": "lib/main.dart", "api": "/api/v1", "audience": "alumnos"},
    "kitchen": {"config": "kitchen_web", "output": "app/build/kitchen/web", "origin": "http://cocina.localhost:18080",
                "target": "lib/main_portal_api.dart", "api": "/api/legacy/v1/", "audience": "cocina"},
    "administration": {"config": "administration_web", "output": "app/build/administration/web",
                       "origin": "http://administracion.localhost:18080", "target": "lib/main_portal_api.dart",
                       "api": "/api/legacy/v1/", "audience": "administracion"},
}
SOURCE_DIRECTORIES = ("lib", "web", "assets", "app/lib", "app/web", "app/assets")
SOURCE_FILES = ("pubspec.yaml", "pubspec.lock", "app/pubspec.yaml", "app/pubspec.lock")


class BuildError(ValueError):
    """A local build validation failure safe to show without private config."""


def _digest(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def _canonical(data) -> bytes:
    return json.dumps(data, ensure_ascii=False, sort_keys=True, separators=(",", ":")).encode("utf-8")


def _read_json(path: Path):
    try:
        return json.loads(path.read_text(encoding="utf-8-sig"))
    except (OSError, UnicodeError, json.JSONDecodeError) as error:
        raise BuildError("No se pudo leer un JSON requerido; no se muestra su contenido.") from error


def _write_json(path: Path, data) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_name(path.name + ".tmp")
    temporary.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    temporary.replace(path)


def _files(root: Path, *, exclude: set[str] | None = None) -> dict[str, str]:
    result = {}
    for entry in sorted(root.rglob("*")):
        if entry.is_symlink():
            raise BuildError("Una carpeta de fuentes o build contiene enlaces simbólicos; revísala antes de compilar.")
        if entry.is_file():
            relative = entry.relative_to(root).as_posix()
            if relative not in (exclude or set()):
                result[relative] = _digest(entry.read_bytes())
    return result


def source_state(repo: Path) -> dict:
    files = {}
    for name in SOURCE_DIRECTORIES:
        directory = repo / name
        if not directory.is_dir() or directory.is_symlink():
            raise BuildError(f"Falta la carpeta de fuentes {name}.")
        files.update({name + "/" + relative: digest for relative, digest in _files(directory).items()})
    for name in SOURCE_FILES:
        source = repo / name
        if not source.is_file() or source.is_symlink():
            raise BuildError(f"Falta el archivo de dependencias {name}.")
        files[name] = _digest(source.read_bytes())
    return {"sha256": _digest(_canonical(files)), "files": files}


def snapshot(repo: Path, output: Path) -> dict:
    result = {"schemaVersion": 1, "batchId": uuid4().hex,
              "createdAt": datetime.now(timezone.utc).isoformat(), "source": source_state(repo)}
    _write_json(output, result)
    return result


def _validate_web(repo: Path, directory: Path, portal: str) -> None:
    spec = importlib.util.spec_from_file_location("snackup_check_web_build", repo / "deploy/check_web_build.py")
    if not spec or not spec.loader:
        raise BuildError("Falta deploy/check_web_build.py.")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    try:
        module.validate(directory, "/", portal)
    except (OSError, ValueError) as error:
        raise BuildError(f"Build de {portal} inválido: {error}") from error


def record(repo: Path, directory: Path, portal: str, source_snapshot: Path,
           flutter_version: str = "") -> dict:
    batch = _read_json(source_snapshot)
    if not isinstance(batch, dict) or batch.get("schemaVersion") != 1 or not batch.get("batchId"):
        raise BuildError("La instantánea de fuentes no es válida.")
    current = source_state(repo)
    if batch.get("source") != current:
        raise BuildError("Las fuentes cambiaron durante la compilación; se conservan los builds anteriores.")
    _validate_web(repo, directory, portal)
    policy = PORTALS[portal]
    result = {
        "schemaVersion": 1, "scope": "local-consistency-only", "batchId": batch["batchId"],
        "builtAt": datetime.now(timezone.utc).isoformat(), "portal": portal,
        "audience": policy["audience"], "origin": policy["origin"], "api": policy["api"],
        "target": policy["target"], "baseHref": "/", "mode": "release-rest",
        "localCanvasKit": True, "generatedServiceWorker": False,
        "localDemo": False, "reviewMode": False, "flutterVersion": flutter_version,
        "sourceSha256": current["sha256"],
        "artifacts": _files(directory, exclude={MANIFEST, MANIFEST + ".tmp"}),
    }
    _write_json(directory / MANIFEST, result)
    return result


def check_directory(repo: Path, directory: Path, portal: str, source: dict) -> dict:
    if not (directory / MANIFEST).is_file():
        raise BuildError(f"Falta el manifiesto de {portal}. Ejecuta tools/build_integrated_local.ps1.")
    manifest = _read_json(directory / MANIFEST)
    policy = PORTALS[portal]
    expected = {"schemaVersion": 1, "scope": "local-consistency-only", "portal": portal,
                "audience": policy["audience"], "origin": policy["origin"], "api": policy["api"],
                "target": policy["target"], "baseHref": "/", "mode": "release-rest",
                "localCanvasKit": True, "generatedServiceWorker": False,
                "localDemo": False, "reviewMode": False}
    if not isinstance(manifest, dict) or any(manifest.get(k) != v for k, v in expected.items()):
        raise BuildError(f"El manifiesto no corresponde al portal {portal} y a su configuración local.")
    if not isinstance(manifest.get("batchId"), str) or not manifest["batchId"]:
        raise BuildError(f"El build de {portal} no identifica su lote de compilación.")
    if manifest.get("sourceSha256") != source["sha256"]:
        raise BuildError(f"Build desactualizado de {portal}. Ejecuta tools/build_integrated_local.ps1.")
    _validate_web(repo, directory, portal)
    if manifest.get("artifacts") != _files(directory, exclude={MANIFEST}):
        raise BuildError(f"Los archivos compilados de {portal} cambiaron después de su validación.")
    return manifest


def check(repo: Path, config: Path | None = None, build_root: Path | None = None) -> dict:
    if config and build_root:
        raise BuildError("Usa configuración o carpeta de staging, no ambas.")
    configuration = _read_json(config) if config else {}
    if not isinstance(configuration, dict):
        raise BuildError("La configuración local debe ser un objeto JSON.")
    source = source_state(repo)
    manifests = []
    for portal, policy in PORTALS.items():
        directory = build_root / portal if build_root else Path(configuration.get(policy["config"], repo / policy["output"]))
        if not directory.is_absolute():
            raise BuildError("Las rutas de las compilaciones deben ser absolutas.")
        manifests.append(check_directory(repo, directory.resolve(), portal, source))
    if len({item["batchId"] for item in manifests}) != 1:
        raise BuildError("Los tres portales pertenecen a lotes diferentes. Recompílalos juntos.")
    return {"status": "passed", "scope": "local-consistency-only", "portals": list(PORTALS),
            "batchId": manifests[0]["batchId"], "sourceSha256": source["sha256"]}


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("operation", choices=["snapshot", "record", "check"])
    parser.add_argument("--repo", type=Path, default=Path(__file__).resolve().parents[1])
    parser.add_argument("--output", type=Path)
    parser.add_argument("--directory", type=Path)
    parser.add_argument("--portal", choices=list(PORTALS))
    parser.add_argument("--snapshot", type=Path)
    parser.add_argument("--config", type=Path)
    parser.add_argument("--build-root", type=Path)
    parser.add_argument("--flutter-version", default="")
    args = parser.parse_args()
    try:
        repo = args.repo.resolve()
        if args.operation == "snapshot":
            if not args.output:
                raise BuildError("snapshot requiere --output.")
            result = snapshot(repo, args.output)
            result = {"status": "recorded", "batchId": result["batchId"], "sourceSha256": result["source"]["sha256"]}
        elif args.operation == "record":
            if not all((args.directory, args.portal, args.snapshot)):
                raise BuildError("record requiere --directory, --portal y --snapshot.")
            result = record(repo, args.directory.resolve(), args.portal, args.snapshot, args.flutter_version)
            result = {"status": "recorded", "portal": args.portal, "batchId": result["batchId"]}
        else:
            result = check(repo, args.config, args.build_root.resolve() if args.build_root else None)
        print(json.dumps(result, ensure_ascii=False))
        return 0
    except (OSError, ValueError, TypeError, KeyError) as error:
        message = str(error) if isinstance(error, BuildError) else type(error).__name__
        print("Verificación de compilaciones fallida: " + message, file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
