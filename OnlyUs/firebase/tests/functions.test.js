process.env.FIRESTORE_EMULATOR_HOST = '127.0.0.1:8080';
process.env.GCLOUD_PROJECT = 'demo-onlyus';
const fft = require('../functions/node_modules/firebase-functions-test')({ projectId: 'demo-onlyus' });
const fns = require('../functions/index.js');
const admin = require('../functions/node_modules/firebase-admin');
const db = admin.firestore();
let pass = 0, fail = 0;
const ok = (name, cond, extra) => { if (cond) { pass++; console.log('ok   ', name); } else { fail++; console.log('FAIL ', name, extra || ''); } };
const call = (fn, uid, data) => fft.wrap(fns[fn])({ data, auth: uid ? { uid, token: {} } : undefined });
const rejects = async (name, p, code) => { try { await p; ok(name, false, 'did not reject'); } catch (e) { ok(name, !code || e.code === code, `got ${e.code}: ${e.message}`); } };
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

(async () => {
  // Start from an empty database.
  for (const col of ['users', 'couples', 'invites']) await db.recursiveDelete(db.collection(col));

  await rejects('signed-out cannot create', call('createCouple', null, { name: 'X' }), 'unauthenticated');
  const made = await call('createCouple', 'samir', { name: 'Samir' });
  ok('invite code is 8 chars', /^[A-Z2-9]{8}$/.test(made.code), made.code);
  const cid = made.coupleId;
  let c = (await db.doc(`couples/${cid}`).get()).data();
  ok('couple starts with one member', c.members.length === 1 && c.members[0] === 'samir');
  await rejects('cannot create a second couple', call('createCouple', 'samir', { name: 'Samir' }), 'failed-precondition');
  await rejects('wrong code rejected', call('requestJoin', 'maryana', { name: 'Maryana', code: 'AAAAAAAA' }), 'not-found');
  await rejects('own invitation rejected', call('requestJoin', 'samir', { name: 'Samir', code: made.code }));

  const req = await call('requestJoin', 'maryana', { name: 'Maryana', code: made.code.toLowerCase() });
  ok('joiner told who invited', req.creatorName === 'Samir', JSON.stringify(req));
  c = (await db.doc(`couples/${cid}`).get()).data();
  ok('joining needs approval (still one member)', c.members.length === 1 && c.pendingUid === 'maryana');
  await rejects('second requester blocked while one is pending', call('requestJoin', 'eve', { name: 'Eve', code: made.code }), 'failed-precondition');
  await rejects('joiner cannot approve themselves', call('respondJoin', 'maryana', { accept: true }));

  await call('respondJoin', 'samir', { accept: false });
  c = (await db.doc(`couples/${cid}`).get()).data();
  ok('decline clears the request', c.pendingUid === null && c.members.length === 1);
  ok('declined joiner released', !(await db.doc('users/maryana').get()).get('pendingCoupleId'));

  await call('requestJoin', 'maryana', { name: 'Maryana', code: made.code });
  await call('respondJoin', 'samir', { accept: true });
  c = (await db.doc(`couples/${cid}`).get()).data();
  ok('accepted: exactly two members', c.members.length === 2 && c.members.includes('maryana'));
  ok('joiner linked', (await db.doc('users/maryana').get()).get('coupleId') === cid);
  ok('invite destroyed after use', !(await db.doc(`invites/${made.code}`).get()).exists);
  await rejects('third person cannot join with the old code', call('requestJoin', 'eve', { name: 'Eve', code: made.code }), 'not-found');
  await rejects('nothing left to approve', call('respondJoin', 'samir', { accept: true }), 'failed-precondition');

  // Triggers (run by the emulator-less wrapper against real emulator data)
  const mk = async (col, data) => { const ref = db.collection(`couples/${cid}/${col}`).doc(); await ref.set(data); return ref; };
  const fire = async (fn, ref, params) => fft.wrap(fns[fn])({ data: await ref.get(), params });

  let e = await mk('events', { type: 'love', kind: 'kiss', from: 'samir', to: 'maryana', status: 'sent' });
  await fire('onEventCreated', e, { cid, eid: e.id });
  ok('no push token → no_device (not falsely "pushed")', (await e.get()).get('status') === 'no_device', (await e.get()).get('status'));
  ok('receipt token stored server-side', (await db.doc(`couples/${cid}/receipts/events_${e.id}`).get()).exists);

  await db.doc(`couples/${cid}/members/maryana`).update({ mutedUntil: admin.firestore.Timestamp.fromMillis(Date.now() + 3600e3) });
  e = await mk('events', { type: 'love', kind: 'hug', from: 'samir', to: 'maryana', status: 'sent' });
  await fire('onEventCreated', e, { cid, eid: e.id });
  ok('paused receiver → held, nothing pushed', (await e.get()).get('status') === 'held');
  let a = await mk('alarms', { from: 'samir', to: 'maryana', status: 'sent', instant: true, fireAt: admin.firestore.Timestamp.now() });
  await fire('onAlarmCreated', a, { cid, aid: a.id });
  ok('paused receiver → alarm declined', (await a.get()).get('status') === 'declined' && (await a.get()).get('failReason') === 'paused');

  await db.doc(`couples/${cid}/members/maryana`).update({ mutedUntil: null, allowWake: false });
  a = await mk('alarms', { from: 'samir', to: 'maryana', status: 'sent', instant: false, fireAt: admin.firestore.Timestamp.now() });
  await fire('onAlarmCreated', a, { cid, aid: a.id });
  ok('wake-ups off → alarm declined', (await a.get()).get('failReason') === 'wake_off');

  e = await mk('events', { type: 'love', kind: 'kiss', from: 'eve', to: 'maryana', status: 'sent' });
  await fire('onEventCreated', e, { cid, eid: e.id });
  ok('event from a non-member is ignored', (await e.get()).get('status') === 'sent');

  // Delivery receipt endpoint
  e = await mk('events', { type: 'love', kind: 'miss', from: 'maryana', to: 'samir', status: 'sent' });
  await fire('onEventCreated', e, { cid, eid: e.id });
  await e.update({ status: 'pushed' }); // as if Apple had accepted it
  const token = (await db.doc(`couples/${cid}/receipts/events_${e.id}`).get()).get('token');
  const hit = (t) => new Promise((resolve) => {
    const res = { code: 0, on() { return this; }, once() { return this; }, emit() {}, setHeader() {}, getHeader() {}, status(c) { this.code = c; return this; }, send() { resolve(this.code); }, end() { resolve(this.code); } };
    fns.receipt({ query: { c: cid, k: 'events', i: e.id, t }, method: 'POST', headers: {}, header: () => '', get: () => '', on() { return this; } }, res);
  });
  ok('receipt with wrong token refused', (await hit('x'.repeat(36))) === 403);
  ok('still not delivered', (await e.get()).get('status') !== 'delivered');
  ok('receipt with right token accepted', (await hit(token)) === 204);
  ok('now marked delivered', (await e.get()).get('status') === 'delivered');

  // Disconnect deletes everything
  await call('leaveCouple', 'maryana', {});
  ok('couple deleted', !(await db.doc(`couples/${cid}`).get()).exists);
  ok('history deleted', (await db.collection(`couples/${cid}/events`).get()).empty);
  ok('both people released', !(await db.doc('users/samir').get()).get('coupleId') && !(await db.doc('users/maryana').get()).get('coupleId'));

  console.log(`\n${pass} passed, ${fail} failed`);
  fft.cleanup();
  process.exit(fail ? 1 : 0);
})().catch((err) => { console.error(err); process.exit(1); });
