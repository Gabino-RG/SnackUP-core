import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';

// The emulator host and demo project are deliberately fixed to local testing.
const host = process.env.FIRESTORE_EMULATOR_HOST ?? '127.0.0.1:8080';
assert.match(host, /^(127\.0\.0\.1|localhost):\d+$/);
const project = 'demo-snackup-sprint9';
const root = `projects/${project}/databases/(default)/documents`;
const base = `http://${host}/v1/${root}`;
const suffix = randomUUID();
const manager = 'fulfillment-manager-' + suffix;
const stranger = 'fulfillment-other-' + suffix;
const student = 'fulfillment-student-' + suffix;
const cafe = 'fulfillment-cafe-' + suffix;
const product = 'fulfillment-product-' + suffix;
const order = 'fulfillment-order-' + suffix;

function token(uid) {
  const encode = value => Buffer.from(JSON.stringify(value)).toString('base64url');
  const now = Math.floor(Date.now() / 1000);
  return encode({ alg: 'none', typ: 'JWT' }) + '.' + encode({ sub: uid, user_id: uid,
    iat: now, exp: now + 3600, aud: project, iss: `https://securetoken.google.com/${project}`,
    email: uid + '@utsjr.edu.mx', firebase: { sign_in_provider: 'password' } }) + '.';
}
function field(value) {
  if (value === null) return { nullValue: null };
  if (typeof value === 'boolean') return { booleanValue: value };
  if (typeof value === 'string') return { stringValue: value };
  if (typeof value === 'number') return Number.isInteger(value)
    ? { integerValue: String(value) } : { doubleValue: value };
  if (Array.isArray(value)) return { arrayValue: { values: value.map(field) } };
  return { mapValue: { fields: fields(value) } };
}
const fields = value => Object.fromEntries(Object.entries(value).map(([key, value]) => [key, field(value)]));
const timestamp = fieldPath => ({ fieldPath, setToServerValue: 'REQUEST_TIME' });
const write = (path, value, stamp, patch = false) => ({
  update: { name: `${root}/${path}`, fields: fields(value) },
  ...(patch ? { updateMask: { fieldPaths: Object.keys(value) } } : {}),
  ...(stamp ? { updateTransforms: [timestamp(stamp)] } : {}),
});
async function request(uid, path, value) {
  return fetch(base + path, { method: value ? 'POST' : 'GET',
    headers: { Authorization: 'Bearer ' + (uid === 'owner' ? uid : token(uid)), 'Content-Type': 'application/json' },
    body: value ? JSON.stringify(value) : undefined });
}
const commit = (uid, ...writes) => request(uid, ':commit', { writes });
let checked = 0;
async function expect(label, pending, status = 200) {
  const response = await pending;
  const body = await response.text();
  assert.equal(response.status, status, `${label}: ${body}`);
  checked++;
  console.log('OK ' + label);
}
async function document(path) {
  const response = await request('owner', '/' + path);
  assert.equal(response.status, 200, await response.clone().text());
  return response.json();
}
const integer = (doc, key) => Number(doc.fields[key]?.integerValue ?? 0);
const productData = { businessId: cafe, name: 'Agua', category: 'BEBIDAS', price: 20,
  stock: 1, isAvailable: true, isFeatured: false };
const orderData = { businessId: cafe, userId: student, status: 'pending', items: [
  { productId: product, quantity: 1, price: 20, name: 'Agua', notes: '' },
] };
const change = (id, status, reserved, reason) => write('orders/' + id, {
  status, stockReserved: reserved, ...(reason ? { cancellationReason: reason } : {}),
}, 'statusUpdatedAt', true);
function inventory(id, productId, action, beforeStock, beforeReserved, quantity = 1, itemIndex = 0) {
  return write('products/' + productId, {
    stock: beforeStock + (action === 'reserve' ? -quantity : action === 'release' ? quantity : 0),
    reservedStock: beforeReserved + (action === 'reserve' ? quantity : -quantity),
    stockOperation: { orderId: id, action, quantity, itemIndex, beforeStock, beforeReserved },
  }, 'stockOperation.at', true);
}
await expect('preparar inventario aislado', commit('owner',
  write('users/' + manager, { role: 'business' }), write('users/' + stranger, { role: 'business' }),
  write('users/' + student, { role: 'user' }), write('businesses/' + cafe, { ownerId: manager, isOpen: true }),
  write('products/' + product, productData), write('orders/' + order, orderData)));
await expect('cliente no acepta ni descuenta productos', commit(student,
  change(order, 'preparing', true), inventory(order, product, 'reserve', 1, 0)), 403);
await expect('otro negocio no reserva inventario ajeno', commit(stranger,
  change(order, 'preparing', true), inventory(order, product, 'reserve', 1, 0)), 403);
await expect('aceptar sin descuento atómico se rechaza', commit(manager, change(order, 'preparing', true)), 403);
await expect('descontar sin aceptar pedido se rechaza', commit(manager, inventory(order, product, 'reserve', 1, 0)), 403);
await expect('aceptar reserva la última unidad', commit(manager,
  change(order, 'preparing', true), inventory(order, product, 'reserve', 1, 0)));
let stored = await document('products/' + product);
assert.equal(integer(stored, 'stock'), 0);
assert.equal(integer(stored, 'reservedStock'), 1);
await expect('pedido aceptado no puede volver a descontar', commit(manager,
  change(order, 'preparing', true), inventory(order, product, 'reserve', 0, 1)), 403);
await expect('producto comprometido no puede eliminarse', commit(manager, { delete: root + '/products/' + product }), 403);
await expect('cliente no cancela un pedido ya reservado', commit(student,
  write('orders/' + order, { status: 'cancelled', cancelledBy: 'customer',
    cancellationReason: 'Cancelado por el cliente' }, 'statusUpdatedAt', true)), 403);
await expect('negocio no puede liberar contador por edición manual', commit(manager,
  write('products/' + product, { reservedStock: 0 }, null, true)), 403);
await expect('negocio puede ocultar producto sin alterar reserva', commit(manager,
  write('products/' + product, { isAvailable: false }, null, true)));
await expect('preparación a listo no vuelve a descontar', commit(manager, change(order, 'ready', true)));
await expect('cancelar reservado sin reponer se rechaza', commit(manager,
  change(order, 'cancelled', false, 'Sin insumos')), 403);
await expect('cancelar listo devuelve exactamente una unidad', commit(manager,
  change(order, 'cancelled', false, 'Sin insumos'), inventory(order, product, 'release', 0, 1)));
stored = await document('products/' + product);
assert.equal(integer(stored, 'stock'), 1);
assert.equal(integer(stored, 'reservedStock'), 0);
assert.equal(stored.fields.isAvailable.booleanValue, false);
await expect('cancelación repetida no crea unidades', commit(manager,
  change(order, 'cancelled', false, 'Sin insumos'), inventory(order, product, 'release', 1, 0)), 403);

// Old preparing/ready documents never had stock deducted. They can finish or
// cancel while products are missing, but cannot claim a new reservation.
for (const oldStatus of ['preparing', 'ready']) {
  for (const marker of [undefined, false]) {
    const id = `legacy-${oldStatus}-${marker}-${suffix}`;
    const legacy = { ...orderData, status: oldStatus,
      items: [{ ...orderData.items[0], productId: 'legacy-deleted-product' }],
      ...(marker === undefined ? {} : { stockReserved: marker }) };
    await expect('preparar legado ' + id, commit('owner', write('orders/' + id, legacy)));
    await expect('cancelar legado no repone ' + id, commit(manager, change(id, 'cancelled', false, 'Pedido anterior')));
    assert.equal(integer(await document('products/' + product), 'stock'), 1);
  }
}
const completedLegacy = 'legacy-completed-' + suffix;
await expect('preparar listo legado', commit('owner', write('orders/' + completedLegacy,
  { ...orderData, status: 'ready' })));
await expect('completar legado no repone ni descuenta', commit(manager, change(completedLegacy, 'completed', false)));

const completed = 'completed-' + suffix;
await expect('preparar otro pedido', commit('owner', write('orders/' + completed, orderData),
  write('products/' + product, { isAvailable: true }, null, true)));
await expect('aceptar segundo pedido', commit(manager, change(completed, 'preparing', true),
  inventory(completed, product, 'reserve', 1, 0)));
await expect('marcar segundo listo', commit(manager, change(completed, 'ready', true)));
await expect('completar sin liberar reserva se rechaza', commit(manager, change(completed, 'completed', false)), 403);
await expect('completar consume reserva sin devolver stock', commit(manager, change(completed, 'completed', false),
  inventory(completed, product, 'consume', 0, 1)));
stored = await document('products/' + product);
assert.equal(integer(stored, 'stock'), 0);
assert.equal(integer(stored, 'reservedStock'), 0);
await expect('completado no se cancela ni repone', commit(manager, change(completed, 'cancelled', false, 'No'),
  inventory(completed, product, 'release', 0, 0)), 403);
await expect('producto ya entregado puede eliminarse', commit(manager, { delete: root + '/products/' + product }));

// Eight lines must fit Firestore's rule-access budgets, including each product
// and the order's getAfter checks. Atomic failure keeps every product intact.
const eight = Array.from({ length: 8 }, (_, i) => 'inventory-eight-' + i + '-' + suffix);
const eightOrder = 'eight-reservations-' + suffix;
await expect('preparar ocho productos', commit('owner', ...eight.map(id => write('products/' + id, productData)),
  write('orders/' + eightOrder, { ...orderData, items: eight.map(id => ({ ...orderData.items[0], productId: id })) })));
await expect('ocho productos se reservan atómicamente', commit(manager, change(eightOrder, 'preparing', true),
  ...eight.map((id, i) => inventory(eightOrder, id, 'reserve', 1, 0, 1, i))));
await expect('ocho productos se reponen atómicamente', commit(manager, change(eightOrder, 'cancelled', false, 'Sin insumos'),
  ...eight.map((id, i) => inventory(eightOrder, id, 'release', 0, 1, 1, i))));

// Competing clients read the same version. An atomic precondition prevents the
// loser from overselling; a fresh read confirms it cannot reserve the last unit.
const raceProduct = 'race-product-' + suffix;
const races = ['race-a-', 'race-b-'].map(prefix => prefix + suffix);
await expect('preparar última unidad para dos aceptaciones', commit('owner', write('products/' + raceProduct, productData),
  ...races.map(id => write('orders/' + id, { ...orderData, items: [{ ...orderData.items[0], productId: raceProduct }] }))));
const original = await document('products/' + raceProduct);
const results = await Promise.all(races.map(id => {
  const stockWrite = inventory(id, raceProduct, 'reserve', 1, 0);
  stockWrite.currentDocument = { updateTime: original.updateTime };
  return commit(manager, change(id, 'preparing', true), stockWrite);
}));
assert.deepEqual(results.map(value => value.status).sort(), [200, 403]);
for (const response of results) await response.text();
stored = await document('products/' + raceProduct);
assert.equal(integer(stored, 'stock'), 0);
assert.equal(integer(stored, 'reservedStock'), 1);
checked++;
console.log('OK dos aceptaciones rivales conservan una sola reserva');

const scheduled = (id, date) => {
  const scheduledOrder = write('orders/' + id + '-' + suffix, {
    ...orderData, totalPrice: 20, paymentMethod: 'Efectivo',
    items: [{ ...orderData.items[0], productId: eight[0] }],
  }, 'createdAt');
  scheduledOrder.update.fields.scheduledPickupTime = { timestampValue: date.toISOString() };
  return commit(student, scheduledOrder);
};
await expect('servidor rechaza hora programada pasada', scheduled('past', new Date(Date.now() - 60000)), 403);
await expect('servidor acepta hora programada futura', scheduled('future', new Date(Date.now() + 3600000)));

const sharedProduct = 'shared-reservations-' + suffix;
const firstSharedOrder = 'shared-order-one-' + suffix;
const secondSharedOrder = 'shared-order-two-' + suffix;
await expect('preparar dos pedidos que comparten inventario', commit('owner',
  write('products/' + sharedProduct, { ...productData, stock: 3 }),
  write('orders/' + firstSharedOrder, { ...orderData, items: [{ ...orderData.items[0], productId: sharedProduct }] }),
  write('orders/' + secondSharedOrder, { ...orderData, items: [{ ...orderData.items[0], productId: sharedProduct, quantity: 2 }] })));
await expect('primer pedido compromete una unidad', commit(manager, change(firstSharedOrder, 'preparing', true),
  inventory(firstSharedOrder, sharedProduct, 'reserve', 3, 0)));
await expect('segundo pedido compromete las otras dos unidades', commit(manager, change(secondSharedOrder, 'preparing', true),
  inventory(secondSharedOrder, sharedProduct, 'reserve', 2, 1, 2)));
await expect('cancelar primero conserva la reserva del segundo', commit(manager, change(firstSharedOrder, 'cancelled', false, 'Sin insumos'),
  inventory(firstSharedOrder, sharedProduct, 'release', 0, 3)));
stored = await document('products/' + sharedProduct);
assert.equal(integer(stored, 'stock'), 1);
assert.equal(integer(stored, 'reservedStock'), 2);
await expect('segundo pedido compartido pasa a listo', commit(manager, change(secondSharedOrder, 'ready', true)));
await expect('entregar segundo no devuelve unidades vendidas', commit(manager, change(secondSharedOrder, 'completed', false),
  inventory(secondSharedOrder, sharedProduct, 'consume', 1, 2, 2)));
stored = await document('products/' + sharedProduct);
assert.equal(integer(stored, 'stock'), 1);
assert.equal(integer(stored, 'reservedStock'), 0);

const cancelRaceProduct = 'cancel-race-product-' + suffix;
const cancelRaceOrder = 'cancel-race-order-' + suffix;
await expect('preparar carrera aceptación y cancelación de cliente', commit('owner',
  write('products/' + cancelRaceProduct, productData),
  write('orders/' + cancelRaceOrder, { ...orderData, items: [{ ...orderData.items[0], productId: cancelRaceProduct }] })));
const cancelRace = await Promise.all([
  commit(manager, change(cancelRaceOrder, 'preparing', true), inventory(cancelRaceOrder, cancelRaceProduct, 'reserve', 1, 0)),
  commit(student, write('orders/' + cancelRaceOrder, { status: 'cancelled', cancelledBy: 'customer',
    cancellationReason: 'Cancelado por el cliente' }, 'statusUpdatedAt', true)),
]);
assert.deepEqual(cancelRace.map(response => response.status).sort(), [200, 403]);
for (const response of cancelRace) await response.text();
stored = await document('products/' + cancelRaceProduct);
const cancelled = (await document('orders/' + cancelRaceOrder)).fields.status.stringValue === 'cancelled';
assert.equal(integer(stored, 'stock'), cancelled ? 1 : 0);
assert.equal(integer(stored, 'reservedStock'), cancelled ? 0 : 1);
checked++;
console.log('OK carrera aceptación y cancelación deja inventario consistente');
console.log(`${checked} comprobaciones de inventario aprobadas`);
