// Read-only browser acceptance of the staff visual refresh on the local server.
// UI sign-in/out are the only intended persistent changes. No seeds, API mocks,
// direct SQL, student-app navigation, order actions or business writes are used.
'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const { execFileSync } = require('node:child_process');
assert.equal(process.env.ALLOW_LOCAL_STAFF_VISUAL_CHECK, 'YES', 'Explicit local opt-in required');
const { chromium, webkit } = require(process.env.SNACKUP_PLAYWRIGHT || 'playwright');
const repo = path.resolve(__dirname, '..');
const root = path.join(repo, 'backend/reports/staff-visual-refresh');
const output = path.join(root, new Date().toISOString().replace(/[:.]/g, '-'));
fs.mkdirSync(output, { recursive: true });
const portals = [
  { key: 'administration', origin: 'http://administracion.localhost:18080',
    account: 'master@staff.example.edu', role: 'admin', heading: 'Acceso a Administración', refresh: 'Actualizar datos' },
  { key: 'kitchen', origin: 'http://cocina.localhost:18080', account: 'operator@staff.example.edu',
    role: 'business', heading: 'Acceso a Cocina', refresh: 'Actualizar tablero' },
];
// Public local QA credential, already documented in INTEGRACION_LOCAL.md.
const password = 'SnackUP-Prueba-V32!';
const sizes = [{ width: 1440, height: 1000 }, { width: 390, height: 844 }, { width: 360, height: 800 }];
const availableSizes = [...sizes, { width: 320, height: 800 }];
const selectedSizes = process.env.STAFF_VISUAL_WIDTHS ? availableSizes.filter(s => process.env.STAFF_VISUAL_WIDTHS.split(',').includes(String(s.width))) : sizes;
const selectedPortals = process.env.STAFF_VISUAL_PORTALS ? portals.filter(p => process.env.STAFF_VISUAL_PORTALS.split(',').includes(p.key)) : portals;
assert.ok(selectedSizes.length && selectedPortals.length);
const report = { success: false, startedAt: new Date().toISOString(), localOnly: true,
  scope: { portals: selectedPortals.map(p => p.key), viewports: selectedSizes },
  mutationScope: 'UI authentication, appearance preference and read-only navigation; no business writes',
  source: 'Existing accounts and PostgreSQL records through the actual UI/API; no synthetic business data',
  limits: ['Mobile means browser viewport; this run does not certify a new physical phone test.',
    'Screenshots remain local and may include the existing QA business name and history.',
    'This checks the five staff presentation changes, not every app function or load capacity.',
    'Native Windows WebKit is reloaded after resize; live resizing/Safari on device are not certified.'],
  results: [], invariants: null };
function save() { fs.writeFileSync(path.join(output, 'report.json'), JSON.stringify(report, null, 2) + '\n'); }
function txt(page, label) {
  const escaped = label.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  return page.getByText(label, { exact: true }).or(page.getByLabel(new RegExp('(?:^|\\n)' + escaped + '(?:\\n|$)'))).first();
}
function responseAt(page, portal, route, method = 'GET') {
  return page.waitForResponse(r => new URL(r.url()).origin === portal.origin &&
    new URL(r.url()).pathname === route && r.request().method() === method, { timeout: 60000 });
}
async function semantics(page) {
  await page.locator('flutter-view').waitFor({ state: 'attached', timeout: 60000 });
  const button = page.getByRole('button', { name: 'Enable accessibility', exact: true });
  if (await button.count()) await button.dispatchEvent('click');
}
async function loaded(page, portal) {
  await semantics(page);
  await page.getByRole('button', { name: portal.refresh, exact: true, disabled: false }).first().waitFor({ timeout: 60000 });
  await page.getByRole('button', { name: 'Cerrar sesión', exact: true }).first().waitFor();
  assert.equal(new URL(page.url()).origin, portal.origin);
  assert.equal(await txt(page, 'No se pudieron cargar los datos').count(), 0);
}
async function signIn(page, portal, sessionStarted) {
  const [options] = await Promise.all([responseAt(page, portal, '/api/legacy/v1/auth/options'),
    page.goto(portal.origin + '/', { waitUntil: 'domcontentloaded' })]);
  assert.equal(options.status(), 200);
  await semantics(page); await txt(page, portal.heading).waitFor();
  const loginLabel = portal.key === 'kitchen' ? 'Usuario o correo electrónico' : 'Correo electrónico';
  for (const [label, value] of [[loginLabel, portal.account], ['Contraseña', password]]) {
    const field = page.getByRole('textbox', { name: label, exact: true });
    await field.click(); await field.press('ControlOrMeta+A');
    await field.pressSequentially(value); await field.press('Tab');
  }
  const profile = responseAt(page, portal, '/api/legacy/v1/users/me')
    .then(response => ({ response }), error => ({ error }));
  const [login] = await Promise.all([responseAt(page, portal, '/api/legacy/v1/auth/login', 'POST'),
    page.getByRole('button', { name: 'Entrar', exact: true }).dispatchEvent('click')]);
  assert.equal(login.status(), 200); sessionStarted();
  const observed = await profile; if (observed.error) throw observed.error;
  const me = observed.response; assert.equal(me.status(), 200); assert.equal((await me.json()).role, portal.role);
  await loaded(page, portal);
}
async function signOut(page, portal) {
  const [response] = await Promise.all([responseAt(page, portal, '/api/legacy/v1/auth/logout', 'POST'),
    page.getByRole('button', { name: 'Cerrar sesión', exact: true }).first().dispatchEvent('click')]);
  assert.ok([200, 204].includes(response.status())); await txt(page, portal.heading).waitFor();
}
async function theme(page, dark) {
  const target = dark ? 'Activar modo oscuro' : 'Activar modo claro';
  const already = dark ? 'Activar modo claro' : 'Activar modo oscuro';
  const toggle = page.getByRole('button', { name: target, exact: true });
  if (await toggle.count()) await toggle.dispatchEvent('click');
  await page.getByRole('button', { name: already, exact: true }).waitFor();
  await page.waitForTimeout(400); // Allow the existing theme/entrance animation to paint.
}
async function editField(field, value) {
  for (let attempt = 0; attempt < 3; attempt++) {
    await field.click(); await field.press('ControlOrMeta+A'); await field.press('Backspace');
    if (value) await field.pressSequentially(value, { delay: 10 });
    await field.press('Tab');
    if (await field.inputValue() === value) return;
  }
  throw new Error('The search field did not receive the intended keyboard input');
}
async function findContent(page, label, locator) {
  // Flutter content scrolls inside its canvas; use actual wheel input rather
  // than rewriting application state or inferring layout from widget keys.
  let previousY = null;
  const positions = [];
  for (let i = 0; i < 30; i++) {
    const target = locator ?? txt(page, label);
    let delta = 450;
    if (await target.count()) {
      const box = await target.boundingBox();
      positions.push({ iteration: i, count: await target.count(), box });
      if (box) {
        const onScreen = box.y >= 65 && box.y + box.height < page.viewportSize().height - 30;
        if (onScreen && (Math.abs(box.y - 110) < 15 || (previousY !== null && Math.abs(box.y - previousY) < 1))) {
          await page.waitForTimeout(350);
          const settled = await target.boundingBox();
          if (settled && Math.abs(settled.y - box.y) < 1) return target;
        }
        previousY = box.y;
        delta = Math.max(-800, Math.min(800, box.y - 110));
      }
    } else positions.push({ iteration: i, count: 0 });
    await page.mouse.move(page.viewportSize().width * .75, page.viewportSize().height * .65);
    await page.mouse.wheel(0, delta);
    await page.waitForTimeout(350); // Let Flutter's wheel animation and semantics settle.
  }
  report.scrollFailure = { label, positions };
  throw new Error('Could not settle visible section: ' + label);
}
async function top(page) {
  await page.mouse.move(page.viewportSize().width * .75, page.viewportSize().height * .6);
  for (let i = 0; i < 3; i++) { await page.mouse.wheel(0, -16000); await page.waitForTimeout(180); }
}
async function capture(page, name, result, anchorLabel) {
  let anchor;
  if (anchorLabel) {
    const target = await findContent(page, anchorLabel);
    const first = await target.boundingBox();
    await page.waitForTimeout(300);
    const second = await target.boundingBox();
    assert.ok(first && second && Math.abs(first.y - second.y) < 1, 'Capture heading is stable');
    assert.ok(second.y >= 50 && second.y < page.viewportSize().height - 150, 'Capture heading is visible');
    anchor = { label: anchorLabel, y: Math.round(second.y), stable: true };
  }
  await page.evaluate(async () => { await document.fonts.ready; await new Promise(r => requestAnimationFrame(() => requestAnimationFrame(() => requestAnimationFrame(r)))); });
  const overflow = await page.evaluate(() => document.documentElement.scrollWidth > window.innerWidth);
  assert.equal(overflow, false, 'No browser-level horizontal overflow');
  const png = await page.screenshot({ animations: 'disabled' });
  const colors = await page.evaluate(async data => {
    const image = new Image(); image.src = 'data:image/png;base64,' + data; await image.decode();
    const canvas = document.createElement('canvas'); canvas.width = image.width; canvas.height = image.height;
    const ctx = canvas.getContext('2d'); ctx.drawImage(image, 0, 0);
    const pixels = ctx.getImageData(0, 0, image.width, image.height).data; const bins = new Set();
    for (let i = 0; i < pixels.length; i += 64) bins.add((pixels[i] >> 4) * 256 + (pixels[i + 1] >> 4) * 16 + (pixels[i + 2] >> 4));
    return bins.size;
  }, png.toString('base64'));
  assert.ok(colors > 12, 'The screenshot must contain real painted content');
  const file = name + '.png'; fs.writeFileSync(path.join(output, file), png);
  result.screenshots.push({ file, viewport: page.viewportSize(), colorBins: colors, horizontalOverflow: false, anchor }); save();
}
async function nav(page, portal, label) {
  if (portal.key === 'administration') {
    if (page.viewportSize().width < 1100) {
      await page.getByRole('button', { name: /Open navigation menu|Abrir.*menú|menú.*navegación/i }).first().dispatchEvent('click');
    }
    const destination = page.getByRole('button', { name: new RegExp('^' + label + '(?:\\n|$)') }).first();
    await destination.waitFor(); await destination.dispatchEvent('click');
    return;
  }
  const labelPattern = new RegExp('\\b' + label + '\\b');
  const button = page.getByRole('button', { name: labelPattern }).first();
  const tab = page.getByRole('tab', { name: labelPattern }).first();
  let target = await tab.count() ? tab : await button.count() ? button : page.getByLabel(labelPattern).first();
  if (portal.key === 'kitchen') {
    for (const candidate of await page.getByLabel(labelPattern).all()) {
      const rect = await candidate.boundingBox();
      if (rect && rect.height <= 100 && rect.width <= 160 && (page.viewportSize().width >= 1100 ? rect.x < 85 : rect.y > page.viewportSize().height - 110)) {
        target = candidate; break;
      }
    }
  }
  await target.waitFor();
  const box = await target.boundingBox();
  assert.ok(box && box.y >= 0 && box.y + box.height <= page.viewportSize().height, 'Navigation control is visible');
  // Flutter NavigationRail's semantic label sits over its canvas hit region.
  // A real pointer click avoids targeting an inert child text accessibility node.
  await page.mouse.click(box.x + box.width / 2, box.y + box.height / 2);
}
async function filtersExpanded(page, open, result) {
  const filter = page.getByRole('button', { name: /^Filtrar opiniones/ }).first();
  await filter.waitFor();
  const expanded = await filter.getAttribute('aria-expanded');
  const controls = await page.locator('flt-semantics').evaluateAll(nodes => nodes
    .filter(el => /^(Local(?:\s|$)|Todos los locales$)/.test((el.textContent ?? '').trim()) && (el.textContent ?? '').length < 160)
    .map(el => ({ text: el.textContent, top: el.getBoundingClientRect().top, height: el.getBoundingClientRect().height })));
  const contentVisible = controls.some(control => control.height > 0 && control.top >= 0 && control.top < page.viewportSize().height);
  (result.filterTransitions ??= []).push({ width: page.viewportSize().width, before: expanded,
    firstControlVisible: contentVisible, requested: open,
    controls });
  save();
  if ((expanded === null ? contentVisible : expanded === 'true') !== open) await filter.click();
  await page.waitForTimeout(400);
}
async function adminReadOnly(page, result, state, prefix) {
  result.detail = 'metrics'; save();
  await findContent(page, 'Locales con opiniones');
  await capture(page, prefix + '-metrics-light', result);
  await theme(page, true); await capture(page, prefix + '-metrics-dark', result); await theme(page, false);
  await findContent(page, 'Calificaciones por local');
  result.detail = 'local-api-comparison'; save();
  assert.equal(await txt(page, 'Calificación general').count(), 0, 'Global rating KPI removed');
  assert.ok(state.reviews !== null && state.businesses !== null, 'Real administrative responses were observed');
  const campusNow = new Date(Date.now() - 6 * 3600000);
  const start = Date.UTC(campusNow.getUTCFullYear(), campusNow.getUTCMonth(), campusNow.getUTCDate() - 29);
  const filtered = state.reviews.filter(review => {
    if (!review.createdAt) return false;
    const stamp = Date.parse(review.createdAt) - 6 * 3600000;
    return stamp >= start && stamp <= campusNow.getTime();
  });
  for (const business of state.businesses) {
    const escaped = business.name.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
    const local = page.getByLabel(new RegExp('^Calificaciones de ' + escaped + '(?:\\n|$)')).first();
    await local.waitFor({ state: 'attached' });
    const rows = filtered.filter(r => r.businessId === business.id);
    const valid = rows.map(r => r.rating).filter(r => Number.isInteger(r) && r >= 0 && r <= 5);
    const labels = await local.evaluate(el => [el.getAttribute('aria-label'), ...Array.from(el.querySelectorAll('[aria-label]')).map(child => child.getAttribute('aria-label'))].join('\n'));
    if (!valid.length) {
      assert.ok(labels.includes('Sin valoraciones generales'));
      continue;
    }
    const mean = (valid.reduce((a,b) => a+b,0)/valid.length).toFixed(1);
    assert.ok(labels.includes('Promedio general ' + mean + ' de 5 estrellas'),
      'The average must match the actual filtered API records for this local');
    for (let star = 0; star <= 5; star++) {
      const count = valid.filter(r => r === star).length;
      const percent = valid.length ? Math.round(100 * count / valid.length) : 0;
      const label = star + ' estrellas: ' + count + (count === 1 ? ' valoración' : ' valoraciones') + ', ' + percent + ' por ciento';
      assert.ok(labels.includes(label), 'Each per-local histogram must match the actual filtered API records');
    }
  }
  result.checks.push({ name: prefix + '-local-histograms-match-real-api', ok: true,
    localsChecked: state.businesses.length, filteredOpinions: filtered.length });
  await capture(page, prefix + '-local-ratings', result, 'Calificaciones por local');
  result.detail = 'careers-and-reading'; save();
  await findContent(page, 'La opinión por carrera');
  await capture(page, prefix + '-careers', result, 'La opinión por carrera');
  await findContent(page, 'Lectura de los resultados');
  await capture(page, prefix + '-reading', result, 'Lectura de los resultados');
  const action = page.getByRole('button', { name: 'Revisar opiniones de 0–2 estrellas', exact: true });
  result.detail = 'reading-action'; save();
  // This changes only client-side filters, not a review or followup.
  const negatives = filtered.filter(r => Number.isInteger(r.rating) && r.rating >= 0 && r.rating <= 2).length;
  if (negatives) {
    await action.waitFor(); assert.ok(await action.isEnabled());
    await action.dispatchEvent('click'); await txt(page, 'Opiniones del alumnado').waitFor();
    result.checks.push({ name: prefix + '-reading-action-opens-opinions', ok: true });
  } else {
    assert.equal(await action.count(),0);
    result.checks.push({ name: prefix + '-reading-action-only-when-negative-opinions-exist', ok: true,
      navigationActionNotApplicable: 'No negative opinions in the actual filtered data' });
  }
  await nav(page, portals[0], 'Resumen general');
  result.detail = 'empty-filter-and-reset'; save();
  await top(page);
  const search = page.getByRole('textbox', { name: 'Buscar en los comentarios', exact: true });
  if (page.viewportSize().width < 700) {
    await filtersExpanded(page, true, result);
  }
  await findContent(page, 'Buscar en los comentarios', search);
  await editField(search, 'QA-sin-coincidencias-refresh-20261114');
  await findContent(page, 'No hay opiniones que coincidan con los filtros.');
  await capture(page, prefix + '-empty-filter', result);
  await top(page);
  const clearFilters = page.getByRole('button', { name: 'Limpiar filtros', exact: true });
  await findContent(page, 'Limpiar filtros', clearFilters);
  await clearFilters.dispatchEvent('click');
  await top(page);
  if (page.viewportSize().width < 700) await filtersExpanded(page, false, result);
  await top(page);
  assert.ok(state.reviews !== null, 'Real review API response was observed');
  result.checks.push({ name: prefix + '-filters-and-reset', ok: true });
}
async function kitchenReadOnly(page, portal, result, prefix) {
  result.detail = 'kitchen-board'; save();
  await txt(page, 'Gestión de pedidos').waitFor(); await txt(page, 'De la cocina a la entrega').waitFor();
  await capture(page, prefix + '-board', result);
  const field = page.getByRole('textbox', { name: 'Buscar pedido o cliente', exact: true });
  await editField(field, 'QA-sin-coincidencias-refresh-20261114');
  if (page.viewportSize().width < 1100) {
    for (const stage of ['Preparando', 'Listos', 'Nuevos']) {
      const segment = page.getByLabel(new RegExp(stage + ' \\(0\\)')).first();
      await segment.waitFor();
      const box = await segment.boundingBox();
      assert.ok(box && box.y >= 0 && box.y + box.height < page.viewportSize().height);
      await page.mouse.click(box.x + box.width / 2, box.y + box.height / 2);
      await page.waitForTimeout(250);
    }
  }
  await editField(field, '');
  result.checks.push({ name: prefix + '-order-search-and-stages', ok: true });
  for (const [label, heading] of [['Productos', 'Mi catálogo'], ['Historial', 'Historial de pedidos'],
      ['Resumen', 'Resumen de ventas'], ['Mi local', 'Mi local']]) {
    result.detail = 'kitchen-navigation-' + label; save();
    await nav(page, portal, label); await txt(page, heading).waitFor();
    await capture(page, prefix + '-nav-' + label.replace(/\s/g, '-'), result);
    result.checks.push({ name: prefix + '-navigation-' + label, ok: true });
  }
  await nav(page, portal, 'Cocina'); await txt(page, 'Gestión de pedidos').waitFor();
}
async function runEngine(name, engine) {
  const result = { browser: name, success: false, phase: 'launch', checks: [], screenshots: [], cleanup: [],
    pageErrors: [], consoleErrors: [], consoleWarnings: [], dartDiagnostics: [], unexpectedWrites: [], dataMetrics: [] }; report.results.push(result); save();
  let browser, context; const sessions = new Map(); const pending = [];
  try {
    const channel = name === 'chromium' ? process.env.STAFF_CHROMIUM_CHANNEL : undefined;
    browser = await engine.launch({ headless: true, ...(channel ? { channel } : {}) });
    result.browserVersion = browser.version(); result.channel = channel ?? 'bundled';
    context = await browser.newContext({ locale: 'es-MX', viewport: sizes[0] });
    for (const portal of selectedPortals) {
      const page = await context.newPage(); page.setDefaultTimeout(30000);
      const state = { reviews: null, businesses: null };
      page.on('pageerror', e => result.pageErrors.push({ type: e.name, message: e.message.slice(0, 180) }));
      page.on('console', message => { if (message.type() === 'error') result.consoleErrors.push(message.text().slice(0,1500)); });
      page.on('console', message => { if (message.type() === 'warning') result.consoleWarnings.push(message.text().slice(0,1500)); });
      page.on('console', message => { if (['log','error','warning'].includes(message.type()) && /exception|error|overflow|disposed|Null check|assertion|constraints/i.test(message.text())) { result.dartDiagnostics.push(message.text().replaceAll(password,'[redacted]').slice(0,3000)); save(); } });
      page.on('request', request => {
        const u = new URL(request.url());
        if (!u.pathname.startsWith('/api/')) return;
        if (!['GET', 'HEAD', 'OPTIONS'].includes(request.method()) && !/\/auth\/(login|refresh|logout)$/.test(u.pathname)) {
          result.unexpectedWrites.push({ method: request.method(), path: u.pathname });
        }
      });
      page.on('response', response => {
        const u = new URL(response.url());
        if (u.origin !== portal.origin || response.status() !== 200 || response.request().method() !== 'GET') return;
        if (!/\/admin\/(reviews|businesses)$/.test(u.pathname)) return;
        pending.push(response.json().then(body => {
          const key = u.pathname.endsWith('/reviews') ? 'reviews' : 'businesses';
          if (body.pagination?.page === 1) state[key] = [];
          const records = new Map((state[key] ?? []).map(row => [row.id,row]));
          for (const row of body.data) records.set(row.id,row);
          state[key] = [...records.values()];
        }).catch(error => { (result.responseReadErrors ??= []).push({ path: u.pathname, type: error.name }); }));
      });
      result.phase = portal.key + '-login'; save();
      await signIn(page, portal, () => sessions.set(portal.key, page));
      for (const size of selectedSizes) {
        result.phase = portal.key + '-' + size.width; save();
        await page.setViewportSize(size);
        if (name === 'webkit' && process.platform === 'win32') {
          await page.reload({ waitUntil: 'domcontentloaded' }); await loaded(page, portal);
        }
        await semantics(page); await theme(page, false); await top(page);
        const prefix = name + '-' + portal.key + '-' + size.width;
        await capture(page, prefix + '-light', result);
        await theme(page, true); await capture(page, prefix + '-dark', result);
        await theme(page, false);
        if (portal.key === 'administration') { await Promise.all(pending); await adminReadOnly(page, result, state, prefix); }
        else await kitchenReadOnly(page, portal, result, prefix);
      }
      await Promise.all(pending);
      if (state.reviews) {
        result.dataMetrics.push({ source: 'Observed GET admin/reviews and admin/businesses from UI',
          reviewCount: state.reviews.length, localCount: state.businesses?.length ?? null,
          localRatings: [...new Set(state.reviews.map(r => r.businessId))].map((id, index) => {
            const rows = state.reviews.filter(r => r.businessId === id);
            const valid = rows.map(r => r.rating).filter(x => Number.isInteger(x) && x >= 0 && x <= 5);
            return { localOrdinal: index + 1, totalOpinions: rows.length, validRatings: valid.length,
              mean: valid.length ? Number((valid.reduce((a,b) => a+b,0)/valid.length).toFixed(1)) : null,
              histogram: Object.fromEntries([0,1,2,3,4,5].map(star => [star,valid.filter(x => x===star).length])) };
          }), rawBodiesSaved: false });
      }
      await signOut(page, portal); sessions.delete(portal.key); await page.close();
    }
    assert.deepEqual(result.pageErrors, []); assert.deepEqual(result.unexpectedWrites, []);
    assert.deepEqual(result.dartDiagnostics, [], 'No Flutter render/runtime exceptions');
    assert.deepEqual(result.consoleErrors.filter(message => !/server responded with a status of 401 \(Unauthorized\)/.test(message)), [], 'No unexpected browser console errors');
    assert.deepEqual(result.responseReadErrors ?? [], []);
    result.success = true; result.phase = 'complete';
  } catch (error) {
    result.error = { type: error.name, message: error.message.split('\n')[0].slice(0, 180) };
    if (result.detail?.startsWith('kitchen-navigation-')) result.error.navigationDetails = error.message.slice(0, 1600);
    result.failureDetail = result.detail;
    for (const [key, page] of sessions) {
      if (result.detail === 'empty-filter-and-reset') {
        result.filterDiagnostics = await page.getByRole('button').evaluateAll(elements => elements
          .map(el => ({ name: el.getAttribute('aria-label'), expanded: el.getAttribute('aria-expanded') }))
          .filter(item => item.name?.includes('Filtrar opiniones'))).catch(() => []);
      }
      try { await page.screenshot({ path: path.join(output, name + '-' + key + '-failure.png'),
        mask: [page.locator('input,textarea')], animations: 'disabled' }); } catch (_) {}
    }
  } finally {
    for (const [key, page] of sessions) {
      const portal = portals.find(p => p.key === key);
      try { await signOut(page, portal); result.cleanup.push({ portal: key, method: 'UI', signedOut: true }); }
      catch (_) {
        try {
          const response = await context.request.post(portal.origin + '/api/legacy/v1/auth/logout',
            { headers: { Origin: portal.origin }, data: {}, maxRedirects: 0 });
          assert.equal(response.status(), 204);
          result.cleanup.push({ portal: key, method: 'same_origin_logout_fallback', signedOut: true });
        } catch (e) { result.success = false; result.cleanup.push({ portal: key, signedOut: false, error: e.name }); }
      }
    }
    if (context) await context.close(); if (browser) await browser.close(); save();
  }
  console.log(JSON.stringify({ browser: name, success: result.success, phase: result.phase, checks: result.checks.length,
    screenshots: result.screenshots.length, error: result.error, detail: result.failureDetail }));
}
function verifyInvariants() {
  const baseline = JSON.parse(fs.readFileSync(path.join(root, 'baseline.json'), 'utf8').replace(/^\uFEFF/,''));
  const git = args => execFileSync('git', args, { cwd: repo, encoding: 'utf8' }).trim();
  assert.equal(git(['branch','--show-current']), baseline.branch);
  assert.equal(git(['rev-parse','refs/remotes/origin/respaldo/2026-10-13-antes-restablecimiento']), baseline.backup);
  assert.equal(git(['ls-tree','HEAD','lib','test','pubspec.yaml','pubspec.lock','web','assets']), baseline.studentTrackedTrees.join('\n'));
  assert.equal(git(['diff','HEAD','--name-only','--','lib','test','pubspec.yaml','pubspec.lock','web','assets']), '');
  for (const file of baseline.studentBuild) {
    const digest = crypto.createHash('sha256').update(fs.readFileSync(path.join(repo,'build/web',file.path))).digest('hex');
    assert.equal(digest,file.sha256,'Student build remains unchanged: '+file.path);
  }
  return { currentBranch: baseline.branch, backupRefUnchanged: true, studentSourcesUnchanged: true,
    studentBuildFilesUnchanged: baseline.studentBuild.length };
}
function prepareBaseline() {
  const file = path.join(root, 'baseline.json');
  if (fs.existsSync(file)) return;
  const git = args => execFileSync('git', args, { cwd: repo, encoding: 'utf8' }).trim();
  const studentPaths = ['lib','test','pubspec.yaml','pubspec.lock','web','assets'];
  assert.equal(git(['status','--porcelain','--', ...studentPaths]), '', 'Student sources must be clean before a baseline is captured');
  const buildRoot = path.join(repo, 'build/web');
  assert.ok(fs.existsSync(buildRoot), 'An existing student build is required; this checker never builds or edits it');
  const files = [];
  function walk(folder) {
    for (const item of fs.readdirSync(folder, { withFileTypes: true })) {
      const absolute = path.join(folder, item.name);
      if (item.isDirectory()) walk(absolute);
      else if (item.isFile()) files.push({ path: path.relative(buildRoot, absolute).split(path.sep).join('/'),
        sha256: crypto.createHash('sha256').update(fs.readFileSync(absolute)).digest('hex') });
    }
  }
  walk(buildRoot); files.sort((a,b) => a.path.localeCompare(b.path));
  const baseline = { capturedUtc: new Date().toISOString(), branch: git(['branch','--show-current']), head: git(['rev-parse','HEAD']),
    backup: git(['rev-parse','refs/remotes/origin/respaldo/2026-10-13-antes-restablecimiento']),
    studentTrackedTrees: git(['ls-tree','HEAD',...studentPaths]).split('\n'), studentBuild: files };
  fs.writeFileSync(file, JSON.stringify(baseline,null,2) + '\n', { flag: 'wx' });
}
async function main() {
  prepareBaseline(); report.initialInvariants = verifyInvariants();
  save();
  const engines = process.env.STAFF_VISUAL_ENGINES?.split(',') ?? ['chromium', 'webkit'];
  for (const name of engines) { assert.ok(['chromium','webkit'].includes(name)); await runEngine(name,{chromium,webkit}[name]); }
  report.invariants = verifyInvariants(); report.finishedAt = new Date().toISOString();
  report.success = report.results.length === engines.length && report.results.every(r => r.success); save();
  console.log(JSON.stringify({ success: report.success, report: path.join(output,'report.json') }));
  if (!report.success) process.exitCode = 1;
}
main().catch(error => { report.error = { type: error.name, message: error.message.split('\n')[0].slice(0,180) };
  report.finishedAt = new Date().toISOString(); save(); console.error(JSON.stringify(report.error)); process.exitCode = 1; });
