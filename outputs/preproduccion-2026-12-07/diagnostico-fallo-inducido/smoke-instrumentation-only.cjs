// Check the compiled sign-in screens against the running API. No accounts or test data are needed.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { chromium, webkit } = require(process.env.SNACKUP_PLAYWRIGHT || 'playwright');

const origin = process.env.SNACKUP_BROWSER_ORIGIN || 'https://snackup.example.test';
assert.ok(['https://snackup.example.test', 'https://localhost:18443', 'http://localhost:18080'].includes(origin));
const reportPath = process.argv[2] || 'reports/unified/browsers.json';
const staffOrigin = portal => {
  const url = new URL(origin);
  url.hostname = `${portal}.${url.hostname}`;
  return url.origin;
};
const screens = [
  { portal: 'alumnos', origin, path: '/', options: '/api/v1/auth/options', email: 'Correo institucional', submit: 'Iniciar sesión' },
  { portal: 'cocina', origin: staffOrigin('cocina'), path: '/', options: '/api/legacy/v1/auth/options', email: 'Correo electrónico', submit: 'Entrar', heading: 'Acceso a Cocina' },
  { portal: 'administracion', origin: staffOrigin('administracion'), path: '/', options: '/api/legacy/v1/auth/options', email: 'Correo electrónico', submit: 'Entrar', heading: 'Acceso a Administración' },
];
const viewports = [
  { name: 'pc', width: 1440, height: 1000 },
  { name: 'movil', width: 390, height: 844 },
];

function semanticLine(page, label) {
  // Flutter may merge static text into one multiline aria-label.
  const escaped = label.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  return page.getByText(label, { exact: true })
    .or(page.getByLabel(new RegExp('(?:^|\\n)' + escaped + '(?:\\n|$)'))).first();
}

async function checkScreen(browser, screen, viewport, result) {
  const context = await browser.newContext({ locale: 'es-MX',
    viewport: { width: viewport.width, height: viewport.height },
    ignoreHTTPSErrors: origin.startsWith('https:') });
  let page;
  const pageErrors = [];
  let pageErrorCount = 0;
  const network = [];
  const started = performance.now();
  let crashed = false;
  function category(request) {
    const url = new URL(request.url());
    if (url.origin !== screen.origin) return null;
    if (url.pathname === screen.options) return 'auth-options';
    if (/^\/api\/(?:legacy\/)?v1\/auth\/refresh$/.test(url.pathname)) return 'auth-refresh';
    if (url.pathname === '/') return 'document';
    if (url.pathname === '/flutter_bootstrap.js') return 'bootstrap';
    if (url.pathname === '/main.dart.js') return 'application';
    if (url.pathname.startsWith('/canvaskit/')) return 'renderer';
    if (request.resourceType() === 'font') return 'font';
    return null;
  }
  function record(request, extra) {
    const kind = category(request);
    if (!kind || network.length >= 80) return;
    network.push({ kind, method: request.method(), elapsedMs: Math.round(performance.now() - started), ...extra });
  }
  try {
    page = await context.newPage();
    page.setDefaultTimeout(30000);
    // Instrumentation test only: abort the actual GET, never fabricate a response.
    await page.route(url => url.origin === screen.origin && url.pathname === screen.options,
      route => route.request().method() === 'GET' ? route.abort('failed') : route.continue());
    page.on('pageerror', error => {
      pageErrorCount += 1;
      if (pageErrors.length < 20) pageErrors.push(/^[A-Za-z]{1,40}$/.test(error.name) ? error.name : 'Error');
    });
    page.on('crash', () => { crashed = true; });
    page.on('request', request => record(request, { event: 'request' }));
    page.on('response', response => record(response.request(), { event: 'response', status: response.status() }));
    page.on('requestfailed', request => record(request, {
      event: 'failed', errorCode: request.failure()?.errorText?.match(/net::[A-Z_]+/)?.[0] || 'NetworkError',
    }));
    result.phase = 'navigation';
    const [response] = await Promise.all([
      page.waitForResponse(r => {
        const url = new URL(r.url());
        return url.origin === screen.origin && url.pathname === screen.options && r.request().method() === 'GET';
      }, { timeout: 60000 }),
      page.goto(screen.origin + screen.path, { waitUntil: 'domcontentloaded' }).then(response => {
        result.navigationStatus = response?.status() ?? null;
        result.phase = 'options';
        return response;
      }),
    ]);
    result.optionsStatus = response.status();
    assert.equal(result.optionsStatus, 200);
    assert.equal((await response.json()).passwordLogin, true);
    result.phase = 'form';
    await page.locator('flutter-view').waitFor({ state: 'attached' });
    // Flutter's accessibility control enables the same semantic form exposed to assistive technology.
    const email = page.getByRole('textbox', { name: screen.email, exact: true });
    if (!await email.count()) {
      await page.getByRole('button', { name: 'Enable accessibility' }).dispatchEvent('click');
    }
    await email.waitFor();
    if (screen.heading) await semanticLine(page, screen.heading).waitFor();
    await page.getByRole('textbox', { name: 'Contraseña', exact: true }).waitFor();
    result.phase = 'validation';
    await page.getByRole('button', { name: screen.submit, exact: true }).click();
    const errorText = 'Escribe tu contraseña.';
    await page.getByText(errorText).or(page.getByLabel(errorText)).first().waitFor();
    assert.equal(pageErrors.length, 0);
    const screenshotDirectory = path.join(path.dirname(reportPath), path.basename(reportPath, '.json') + '-capturas');
    fs.mkdirSync(screenshotDirectory, { recursive: true });
    result.screenshot = `${result.browser}-${screen.portal}-${viewport.name}.png`;
    // Only the anonymous sign-in form is captured; this check never enters credentials.
    await page.screenshot({ path: path.join(screenshotDirectory, result.screenshot), animations: 'disabled' });
    result.phase = 'complete';
    result.ok = true;
  } catch (error) {
    // Preserve the first failure. Never record cookies, headers, response bodies,
    // raw URLs, lock names, or free-form exception text in published artifacts.
    result.diagnostics = { pageErrors, pageErrorCount, crashed, network };
    if (page && !page.isClosed() && !crashed) {
      try {
        result.diagnostics.state = await Promise.race([
          page.evaluate(async () => {
            const state = {
              readyState: document.readyState,
              secureContext: isSecureContext,
              flutterViews: document.querySelectorAll('flutter-view').length,
              canvases: document.querySelectorAll('canvas').length,
              webLocksAvailable: Boolean(navigator.locks),
            };
            if (navigator.locks) {
              try {
                const snapshot = await Promise.race([
                  navigator.locks.query(),
                  new Promise(resolve => setTimeout(() => resolve(null), 750)),
                ]);
                if (snapshot) state.webLocks = { held: snapshot.held.length, pending: snapshot.pending.length };
              } catch { state.webLocksQueryFailed = true; }
            }
            return state;
          }),
          new Promise(resolve => setTimeout(() => resolve({ inspectionTimedOut: true }), 2000)),
        ]);
      } catch { result.diagnostics.inspectionFailed = true; }
      try {
        const directory = path.join(path.dirname(reportPath), path.basename(reportPath, '.json') + '-capturas');
        fs.mkdirSync(directory, { recursive: true });
        const filename = `${result.browser}-${screen.portal}-${viewport.name}-fallo.png`;
        await page.screenshot({ path: path.join(directory, filename), animations: 'disabled', timeout: 2000 });
        result.diagnostics.screenshot = filename;
      } catch { result.diagnostics.screenshotFailed = true; }
    }
    throw error;
  } finally {
    await context.close();
  }
}

async function main() {
  const results = [];
  for (const [name, engine] of Object.entries({ chromium })) {
    let browser;
    try {
      browser = await engine.launch({ executablePath: "C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe" });
      for (const screen of screens.slice(0, 1)) {
        for (const viewport of viewports.slice(0, 1)) {
        const result = { browser: name, version: browser.version(), portal: screen.portal, origin: screen.origin, path: screen.path, ok: false,
          viewport: viewport.name, width: viewport.width, height: viewport.height,
          ignoreHTTPSErrors: origin.startsWith('https:') };
        results.push(result);
        try {
          await checkScreen(browser, screen, viewport, result);
        } catch (error) {
          result.errorType = error.name;
        }
        console.log(JSON.stringify(result));
        }
      }
    } catch (error) {
      results.push({ browser: name, phase: 'launch', errorType: error.name, ok: false });
    } finally {
      if (browser) await browser.close();
    }
  }
  // Restrict JSON to known paths, status codes and phases. Never collect cookies or response bodies.
  fs.mkdirSync(path.dirname(reportPath), { recursive: true });
  fs.writeFileSync(reportPath, JSON.stringify(results, null, 2) + '\n');
  if (results.some(result => !result.ok)) process.exitCode = 1;
}
main().catch(error => { console.error(error.name); process.exitCode = 1; });
