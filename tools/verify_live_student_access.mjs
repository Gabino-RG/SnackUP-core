import { readFile, mkdir, writeFile } from 'node:fs/promises';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

// Client-only verification. It cannot publish rules or perform document writes.
// Password and Firebase tokens remain in memory and never enter the report.
const project = 'snackup-8fe96';
const repo = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const option = name => {
  const index = process.argv.indexOf(name);
  return index >= 0 ? process.argv[index + 1] : undefined;
};
const credentialPath = option('--credentials') ?? process.env.SNACKUP_BETA_CREDENTIALS_PATH;
const output = resolve(option('--output') ?? resolve(repo, '..', 'output', 'snackup-sprint10-qa',
  'build13-validation', 'live-student-access.json'));
const firestoreBase = `https://firestore.googleapis.com/v1/projects/${project}/databases/(default)/documents`;
const report = {
  project,
  startedAtUtc: new Date().toISOString(),
  account: 'authorized-beta-student',
  method: 'Firebase user ID token; Firestore GET and runQuery only',
  firestoreDocumentWrites: 0,
  administrativeApiCalls: 0,
  checks: [],
  privacy: 'No passwords, tokens, email addresses, document IDs or document bodies are saved.',
  limits: [
    'Tests the currently published Firebase service as a normal application user.',
    'Does not bypass Google administrative MFA, inspect published rule source, or publish local Rules.',
    'Does not prove Android APK build 13 installation, writes, order lifecycle, camera or business-role flows.',
  ],
  sources: [
    'https://firebase.google.com/docs/reference/rest/auth#section-sign-in-email-password',
    'https://firebase.google.com/docs/firestore/use-rest-api',
    'https://firebase.google.com/docs/firestore/reference/rest/v1/projects.databases.documents/get',
    'https://firebase.google.com/docs/firestore/reference/rest/v1/projects.databases.documents/runQuery',
    'https://firebase.google.com/docs/firestore/reference/rest/v1/StructuredQuery',
  ],
};

function record(name, response, expectedHttp, extra = {}) {
  const code = response.body?.error?.status;
  const check = { name, expectedHttp, observedHttp: response.status,
    passed: response.status === expectedHttp, ...extra,
    ...(typeof code === 'string' && /^[A-Z_]+$/.test(code) ? { errorCode: code } : {}),
    ...(response.networkError ? { networkError: true } : {}),
  };
  report.checks.push(check);
  console.log(JSON.stringify(check));
  return check;
}

async function request(url, { token, body } = {}) {
  const parsed = new URL(url);
  const authCall = parsed.origin === 'https://identitytoolkit.googleapis.com'
    && parsed.pathname === '/v1/accounts:signInWithPassword';
  const readCall = parsed.origin === 'https://firestore.googleapis.com'
    && url.startsWith(firestoreBase)
    && (!body || parsed.pathname.endsWith('/documents:runQuery'));
  if (!authCall && !readCall) throw new Error('DISALLOWED_ENDPOINT');
  try {
    const response = await fetch(url, {
      method: body ? 'POST' : 'GET',
      headers: { ...(token ? { Authorization: 'Bearer ' + token } : {}),
        ...(body ? { 'Content-Type': 'application/json' } : {}) },
      body: body ? JSON.stringify(body) : undefined,
      redirect: 'error',
      signal: AbortSignal.timeout(20000),
    });
    let data = null;
    try { data = await response.json(); } catch { /* Never log raw responses. */ }
    return { status: response.status, body: data };
  } catch {
    return { status: null, body: null, networkError: true };
  }
}

const stringField = (document, key) => document?.fields?.[key]?.stringValue;
const documents = response => Array.isArray(response.body)
  ? response.body.filter(row => row.document).map(row => row.document) : [];
const filter = (fieldPath, value) => ({ fieldFilter: { field: { fieldPath }, op: 'EQUAL',
  value: typeof value === 'boolean' ? { booleanValue: value } : { stringValue: value } } });
const query = (collectionId, where) => ({ structuredQuery: {
  from: [{ collectionId }], ...(where ? { where } : {}), limit: 10,
} });
const runQuery = (token, body) => request(firestoreBase + ':runQuery', { token, body });

try {
  if (!credentialPath) throw new Error('CREDENTIAL_PATH_REQUIRED');
  const config = JSON.parse(await readFile(resolve(repo, 'android/app/google-services.json'), 'utf8'));
  if (config.project_info?.project_id !== project) throw new Error('PROJECT_GUARD_FAILED');
  const client = config.client?.find(client => client.client_info?.android_client_info?.package_name === 'com.example.snackup');
  const apiKey = client?.api_key?.[0]?.current_key;
  if (typeof apiKey !== 'string' || !apiKey) throw new Error('CLIENT_CONFIGURATION_INVALID');
  let credential = JSON.parse(await readFile(resolve(credentialPath), 'utf8'));
  if (typeof credential.email !== 'string' || typeof credential.password !== 'string'
      || !credential.email.includes('@') || !credential.password) throw new Error('CREDENTIAL_FORMAT_INVALID');
  const login = await request('https://identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=' + encodeURIComponent(apiKey), {
    body: { email: credential.email, password: credential.password, returnSecureToken: true },
  });
  credential = null;
  record('beta_password_login', login, 200);
  if (login.status !== 200 || typeof login.body?.idToken !== 'string' || typeof login.body?.localId !== 'string') {
    throw new Error('BETA_LOGIN_UNAVAILABLE');
  }
  const token = login.body.idToken;
  const uid = login.body.localId;
  const claims = JSON.parse(Buffer.from(token.split('.')[1], 'base64url').toString('utf8'));
  if (claims.aud !== project || claims.sub !== uid) throw new Error('TOKEN_PROJECT_GUARD_FAILED');
  // Drop the Auth response, including its refresh token, as soon as possible.
  login.body = null;

  const ownProfilePath = firestoreBase + '/users/' + encodeURIComponent(uid);
  const availableProducts = query('products', filter('isAvailable', true));
  const [ownProfile, noAuthProfile, noAuthProducts, businesses, products, ownOrders] = await Promise.all([
    request(ownProfilePath, { token }), request(ownProfilePath), runQuery(undefined, availableProducts),
    runQuery(token, query('businesses')), runQuery(token, availableProducts),
    runQuery(token, query('orders', filter('userId', uid))),
  ]);
  const role = stringField(ownProfile.body, 'role');
  const ownCheck = record('own_profile_as_student', ownProfile, 200,
    { roleIsUser: role === 'user' });
  if (role !== 'user') ownCheck.passed = false;
  record('unauthenticated_own_profile_denied', noAuthProfile, 403,
    { responseBodySuppressed: noAuthProfile.status === 200 });
  record('unauthenticated_available_products_denied', noAuthProducts, 403,
    { responseBodySuppressed: noAuthProducts.status === 200 });
  record('authenticated_businesses_read', businesses, 200,
    { returnedDocumentCount: documents(businesses).length });
  record('authenticated_available_products_read', products, 200,
    { returnedDocumentCount: documents(products).length });
  record('own_orders_query', ownOrders, 200,
    { returnedDocumentCount: documents(ownOrders).length });

  const ownerId = documents(businesses).map(document => stringField(document, 'ownerId'))
    .find(owner => typeof owner === 'string' && owner.length > 0 && owner !== uid);
  if (ownerId && role === 'user') {
    const [otherProfile, foreignOrders] = await Promise.all([
      request(firestoreBase + '/users/' + encodeURIComponent(ownerId), { token }),
      runQuery(token, query('orders', filter('userId', ownerId))),
    ]);
    record('other_user_profile_denied', otherProfile, 403,
      { responseBodySuppressed: true });
    record('foreign_user_orders_query_denied', foreignOrders, 403,
      { responseBodySuppressed: true,
        ...(foreignOrders.status === 200 ? { returnedDocumentCount: documents(foreignOrders).length } : {}) });
  } else {
    for (const name of ['other_user_profile_denied', 'foreign_user_orders_query_denied']) {
      report.checks.push({ name, skipped: true,
        reason: role !== 'user' ? 'Beta profile is not the expected student role.' : 'No other business owner was returned.' });
    }
  }
} catch (error) {
  // Error messages are locally authored codes only; never emit provider bodies,
  // filesystem contents or arbitrary exception messages containing credentials.
  const known = ['CREDENTIAL_PATH_REQUIRED', 'PROJECT_GUARD_FAILED', 'CLIENT_CONFIGURATION_INVALID',
    'CREDENTIAL_FORMAT_INVALID', 'BETA_LOGIN_UNAVAILABLE', 'TOKEN_PROJECT_GUARD_FAILED', 'DISALLOWED_ENDPOINT'];
  report.stopped = known.includes(error?.message) ? error.message : 'LOCAL_OR_NETWORK_FAILURE';
  console.log(JSON.stringify({ stopped: report.stopped }));
} finally {
  report.finishedAtUtc = new Date().toISOString();
  report.passed = !report.stopped && report.checks.every(check => check.passed === true);
  await mkdir(dirname(output), { recursive: true });
  await writeFile(output, JSON.stringify(report, null, 2) + '\n');
  console.log(JSON.stringify({ passed: report.passed, completedChecks: report.checks.length,
    report: output, firestoreDocumentWrites: 0, administrativeApiCalls: 0 }));
  if (!report.passed) process.exitCode = 1;
}
