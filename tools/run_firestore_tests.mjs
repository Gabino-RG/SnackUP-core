import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

// Refuse to run unless an explicitly selected local emulator is available.
assert.match(process.env.FIRESTORE_EMULATOR_HOST ?? '', /^(127\.0\.0\.1|localhost):\d+$/,
  'Run inside firebase emulators:exec, using a demo project.');
const root = fileURLToPath(new URL('../', import.meta.url));
for (const file of [
  'test/firestore_sprint9.mjs',
  'test/firestore_product_photos.mjs',
  'test/firestore_order_fulfillment.mjs',
]) {
  const result = spawnSync(process.execPath, [file], {
    cwd: root,
    env: process.env,
    stdio: 'inherit',
    timeout: 180_000,
  });
  if (result.error) throw result.error;
  assert.equal(result.status, 0, `${file} failed`);
}
console.log('All three isolated Firestore suites passed.');
