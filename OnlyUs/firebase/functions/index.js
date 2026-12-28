'use strict';
/**
 * OnlyUs backend.
 *
 *  - Pairing (create / request / approve / leave) is done here, in
 *    transactions, so a couple can never have more than two members and
 *    nobody joins without the creator's explicit approval.
 *  - Every love tap and alarm written by a client is turned into an Apple
 *    push here, after the receiver's own mute / limit settings are applied.
 *  - /receipt lets the receiver's Notification Service Extension confirm
 *    delivery even when the app itself is not running.
 */
const { onDocumentCreated, onDocumentUpdated } = require('firebase-functions/v2/firestore');
const { onCall, onRequest, HttpsError } = require('firebase-functions/v2/https');
const { setGlobalOptions } = require('firebase-functions/v2');
const admin = require('firebase-admin');
const crypto = require('crypto');

admin.initializeApp();
const db = admin.firestore();
const { FieldValue, Timestamp } = admin.firestore;

const REGION = 'us-central1';
setGlobalOptions({ region: REGION, maxInstances: 5, memory: '256MiB' });

// ───────────────────────── helpers ─────────────────────────

const CODE_ALPHABET = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789'; // no 0/O/1/I/L
function newCode() {
  const bytes = crypto.randomBytes(8);
  let out = '';
  for (let i = 0; i < 8; i++) out += CODE_ALPHABET[bytes[i] % CODE_ALPHABET.length];
  return out;
}

function requireAuth(request) {
  if (!request.auth) throw new HttpsError('unauthenticated', 'Please sign in first.');
  return request.auth.uid;
}

function cleanName(raw) {
  const name = String(raw || '').trim().slice(0, 40);
  if (!name) throw new HttpsError('invalid-argument', 'Please enter your name.');
  return name;
}

const DEFAULT_MEMBER = { photoVersion: 0, allowWake: true, quietLove: false, allowHeartbeat: true, mutedUntil: null };

async function memberName(cid, uid) {
  const snap = await db.doc(`couples/${cid}/members/${uid}`).get();
  return (snap.exists && snap.get('name')) || 'Your person';
}

function isMuted(member) {
  const until = member && member.mutedUntil;
  return !!until && until.toMillis() > Date.now();
}

/**
 * Sends one push to one person. Returns 'pushed', 'no_device' or 'push_failed'.
 * opts: { title, body, sound, level, data, thread, background }
 */
async function pushTo(uid, opts) {
  const userSnap = await db.doc(`users/${uid}`).get();
  const token = userSnap.exists ? userSnap.get('fcmToken') : null;
  if (!token) return 'no_device';

  const data = {};
  for (const [k, v] of Object.entries(opts.data || {})) data[k] = String(v);

  const aps = { 'mutable-content': 1, 'content-available': 1 };
  if (opts.sound) aps.sound = opts.sound;
  if (opts.level) aps['interruption-level'] = opts.level;
  if (opts.thread) aps['thread-id'] = opts.thread;

  const message = {
    token,
    data,
    notification: { title: opts.title, body: opts.body },
    apns: {
      headers: { 'apns-priority': '10', 'apns-push-type': 'alert' },
      payload: { aps },
    },
  };
  try {
    await admin.messaging().send(message);
    return 'pushed';
  } catch (err) {
    const code = err && err.code;
    if (code === 'messaging/registration-token-not-registered' || code === 'messaging/invalid-registration-token') {
      await db.doc(`users/${uid}`).update({ fcmToken: FieldValue.delete() }).catch(() => {});
      return 'no_device';
    }
    console.error('push failed', code, err && err.message);
    return 'push_failed';
  }
}

/** Creates a one-time token the receiver's phone uses to confirm delivery. */
async function receiptUrl(cid, kind, id) {
  const token = crypto.randomBytes(18).toString('hex');
  await db.doc(`couples/${cid}/receipts/${kind}_${id}`).set({ token, kind, id, createdAt: FieldValue.serverTimestamp() });
  const project = process.env.GCLOUD_PROJECT || process.env.GCP_PROJECT;
  return `https://${REGION}-${project}.cloudfunctions.net/receipt?c=${cid}&k=${kind}&i=${id}&t=${token}`;
}

/** Sets status only if the document is still in one of `from` states. */
async function advance(ref, from, patch) {
  await db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    if (snap.exists && from.includes(snap.get('status'))) tx.update(ref, patch);
  });
}

// ───────────────────────── pairing ─────────────────────────

exports.createCouple = onCall(async (request) => {
  const uid = requireAuth(request);
  const name = cleanName(request.data && request.data.name);
  const userRef = db.doc(`users/${uid}`);
  const coupleRef = db.collection('couples').doc();
  const code = newCode();

  await db.runTransaction(async (tx) => {
    const user = await tx.get(userRef);
    if (user.exists && (user.get('coupleId') || user.get('pendingCoupleId'))) {
      throw new HttpsError('failed-precondition', 'You are already connected or waiting on a request.');
    }
    const invite = await tx.get(db.doc(`invites/${code}`));
    if (invite.exists) throw new HttpsError('aborted', 'Please try again.');
    tx.set(coupleRef, {
      members: [uid], createdBy: uid, inviteCode: code, pendingUid: null, pendingName: null,
      meetDate: null, meetTitle: '', createdAt: FieldValue.serverTimestamp(),
    });
    tx.set(coupleRef.collection('members').doc(uid), { name, ...DEFAULT_MEMBER, updatedAt: FieldValue.serverTimestamp() });
    tx.set(db.doc(`invites/${code}`), {
      coupleId: coupleRef.id, createdBy: uid,
      expiresAt: Timestamp.fromMillis(Date.now() + 14 * 24 * 3600 * 1000),
    });
    tx.set(userRef, { name, coupleId: coupleRef.id }, { merge: true });
  });
  return { coupleId: coupleRef.id, code };
});

exports.requestJoin = onCall(async (request) => {
  const uid = requireAuth(request);
  const name = cleanName(request.data && request.data.name);
  const code = String((request.data && request.data.code) || '').toUpperCase().replace(/[^A-Z0-9]/g, '');
  if (code.length !== 8) throw new HttpsError('invalid-argument', 'That code does not look right.');

  const userRef = db.doc(`users/${uid}`);
  const inviteRef = db.doc(`invites/${code}`);
  let creator = null;
  let cid = null;

  await db.runTransaction(async (tx) => {
    const [user, invite] = await Promise.all([tx.get(userRef), tx.get(inviteRef)]);
    if (user.exists && user.get('coupleId')) throw new HttpsError('failed-precondition', 'You are already connected to someone.');
    if (!invite.exists || invite.get('expiresAt').toMillis() < Date.now()) {
      throw new HttpsError('not-found', 'That invitation is not valid any more.');
    }
    cid = invite.get('coupleId');
    const coupleRef = db.doc(`couples/${cid}`);
    const couple = await tx.get(coupleRef);
    if (!couple.exists) throw new HttpsError('not-found', 'That invitation is not valid any more.');
    const members = couple.get('members') || [];
    if (members.includes(uid)) throw new HttpsError('failed-precondition', 'This is your own invitation.');
    if (members.length >= 2) throw new HttpsError('failed-precondition', 'This connection is already complete.');
    const pending = couple.get('pendingUid');
    if (pending && pending !== uid) throw new HttpsError('failed-precondition', 'Someone else is already waiting on this invitation.');
    creator = couple.get('createdBy');
    tx.update(coupleRef, { pendingUid: uid, pendingName: name });
    tx.set(userRef, { name, pendingCoupleId: cid }, { merge: true });
  });

  await pushTo(creator, {
    title: 'OnlyUs', body: `${name} wants to connect with you. Open OnlyUs to accept.`,
    level: 'active', data: { type: 'pairing' },
  });
  return { coupleId: cid, creatorName: await memberName(cid, creator) };
});

exports.respondJoin = onCall(async (request) => {
  const uid = requireAuth(request);
  const accept = !!(request.data && request.data.accept);
  const userSnap = await db.doc(`users/${uid}`).get();
  const cid = userSnap.get('coupleId');
  if (!cid) throw new HttpsError('failed-precondition', 'No invitation found.');
  const coupleRef = db.doc(`couples/${cid}`);
  let joiner = null;

  await db.runTransaction(async (tx) => {
    const couple = await tx.get(coupleRef);
    if (!couple.exists || couple.get('createdBy') !== uid) throw new HttpsError('permission-denied', 'Only the person who invited can answer.');
    joiner = couple.get('pendingUid');
    if (!joiner) throw new HttpsError('failed-precondition', 'Nobody is waiting.');
    const members = couple.get('members') || [];
    const joinerRef = db.doc(`users/${joiner}`);
    if (accept) {
      if (members.length !== 1) throw new HttpsError('failed-precondition', 'This connection is already complete.');
      tx.update(coupleRef, { members: [members[0], joiner], pendingUid: null, pendingName: null, connectedAt: FieldValue.serverTimestamp() });
      tx.set(coupleRef.collection('members').doc(joiner), {
        name: couple.get('pendingName') || 'Your person', ...DEFAULT_MEMBER, updatedAt: FieldValue.serverTimestamp(),
      });
      tx.set(joinerRef, { coupleId: cid, pendingCoupleId: FieldValue.delete() }, { merge: true });
      tx.delete(db.doc(`invites/${couple.get('inviteCode')}`));
    } else {
      tx.update(coupleRef, { pendingUid: null, pendingName: null });
      tx.set(joinerRef, { pendingCoupleId: FieldValue.delete() }, { merge: true });
    }
  });

  const myName = await memberName(cid, uid);
  await pushTo(joiner, {
    title: 'OnlyUs',
    body: accept ? `${myName} accepted. You are connected.` : `${myName} did not accept the request.`,
    level: 'active', data: { type: 'pairing' },
  });
  return { ok: true };
});

exports.cancelJoin = onCall(async (request) => {
  const uid = requireAuth(request);
  const userRef = db.doc(`users/${uid}`);
  await db.runTransaction(async (tx) => {
    const user = await tx.get(userRef);
    const cid = user.exists ? user.get('pendingCoupleId') : null;
    if (!cid) return;
    const coupleRef = db.doc(`couples/${cid}`);
    const couple = await tx.get(coupleRef);
    if (couple.exists && couple.get('pendingUid') === uid) tx.update(coupleRef, { pendingUid: null, pendingName: null });
    tx.update(userRef, { pendingCoupleId: FieldValue.delete() });
  });
  return { ok: true };
});

/** Disconnect: removes the connection and permanently deletes everything in it. */
exports.leaveCouple = onCall({ timeoutSeconds: 120 }, async (request) => {
  const uid = requireAuth(request);
  const userSnap = await db.doc(`users/${uid}`).get();
  const cid = userSnap.exists ? userSnap.get('coupleId') : null;
  if (!cid) return { ok: true };
  const coupleRef = db.doc(`couples/${cid}`);
  const couple = await coupleRef.get();
  if (!couple.exists) {
    await db.doc(`users/${uid}`).update({ coupleId: FieldValue.delete() });
    return { ok: true };
  }
  const members = couple.get('members') || [];
  if (!members.includes(uid)) throw new HttpsError('permission-denied', 'Not your connection.');
  const myName = await memberName(cid, uid);
  const pending = couple.get('pendingUid');
  const code = couple.get('inviteCode');

  const batch = db.batch();
  for (const m of members) batch.set(db.doc(`users/${m}`), { coupleId: FieldValue.delete() }, { merge: true });
  if (pending) batch.set(db.doc(`users/${pending}`), { pendingCoupleId: FieldValue.delete() }, { merge: true });
  if (code) batch.delete(db.doc(`invites/${code}`));
  await batch.commit();

  await db.recursiveDelete(coupleRef);
  try {
    await admin.storage().bucket().deleteFiles({ prefix: `couples/${cid}/` });
  } catch (e) {
    console.error('storage cleanup', e.message);
  }

  const partner = members.find((m) => m !== uid);
  if (partner) {
    await pushTo(partner, { title: 'OnlyUs', body: `${myName} ended the connection.`, level: 'active', data: { type: 'pairing' } });
  }
  return { ok: true };
});

// ───────────────────────── love taps & pings ─────────────────────────

const LOVE = {
  thinking: { body: (n) => `${n} is thinking of you`, sound: 'love-thinking.wav' },
  miss: { body: (n) => `${n} misses you`, sound: 'love-miss.wav' },
  kiss: { body: (n) => `${n} sent you a kiss`, sound: 'love-kiss.wav' },
  hug: { body: (n) => `${n} sent you a hug`, sound: 'love-hug.wav' },
  beauty: { body: () => 'Wake up, sleeping beauty', sound: 'love-beauty.wav' },
  morning: { body: (n) => `Good morning from ${n}`, sound: 'love-morning.wav' },
  night: { body: (n) => `Goodnight from ${n}`, sound: 'love-night.wav' },
  attention: { body: (n) => `${n} wants your attention`, sound: 'love-attention.wav' },
};

exports.onEventCreated = onDocumentCreated('couples/{cid}/events/{eid}', async (event) => {
  const snap = event.data;
  if (!snap) return;
  const e = snap.data();
  const { cid, eid } = event.params;
  if (e.type === 'sync') return; // history only

  const couple = await db.doc(`couples/${cid}`).get();
  const members = (couple.exists && couple.get('members')) || [];
  if (!members.includes(e.from) || !members.includes(e.to) || e.from === e.to) return;

  const [fromName, toMemberSnap] = await Promise.all([
    memberName(cid, e.from),
    db.doc(`couples/${cid}/members/${e.to}`).get(),
  ]);
  const toMember = toMemberSnap.data() || {};

  // The receiver's own limits always win.
  if (isMuted(toMember) || (e.type === 'heartbeat' && toMember.allowHeartbeat === false)) {
    await advance(snap.ref, ['sent'], { status: 'held' });
    return;
  }

  let body; let sound = 'default'; let level = 'active';
  if (e.type === 'love') {
    const spec = LOVE[e.kind];
    if (!spec) return;
    body = spec.body(fromName); sound = spec.sound;
    if (e.kind === 'attention' || e.kind === 'beauty') level = 'time-sensitive';
  } else if (e.type === 'heartbeat') {
    body = `${fromName} is sending you a heartbeat. Open and hold your heart.`; sound = 'love-heartbeat.wav';
  } else if (e.type === 'voice') {
    body = `${fromName} left you a voice note`;
  } else if (e.type === 'photo') {
    body = `${fromName} added a new memory`;
  } else if (e.type === 'note') {
    body = e.text ? `${fromName}: ${String(e.text).slice(0, 140)}` : `${fromName} wrote you a note`;
  } else {
    return;
  }
  if (toMember.quietLove === true) { level = 'passive'; sound = null; }

  const url = await receiptUrl(cid, 'events', eid);
  const result = await pushTo(e.to, {
    title: fromName, body, sound, level, thread: 'love',
    data: { type: e.type, kind: e.kind || '', cid, id: eid, receipt: url },
  });
  await advance(snap.ref, ['sent'], { status: result });
});

// ───────────────────────── alarms ─────────────────────────

function timeLabel(ts, tz) {
  try {
    return new Intl.DateTimeFormat('en-US', { weekday: 'short', hour: 'numeric', minute: '2-digit', timeZone: tz || 'UTC' }).format(ts.toDate());
  } catch (_) {
    return 'the time they chose';
  }
}

exports.onAlarmCreated = onDocumentCreated('couples/{cid}/alarms/{aid}', async (event) => {
  const snap = event.data;
  if (!snap) return;
  const a = snap.data();
  const { cid, aid } = event.params;

  const couple = await db.doc(`couples/${cid}`).get();
  const members = (couple.exists && couple.get('members')) || [];
  if (!members.includes(a.from) || !members.includes(a.to) || a.from === a.to) return;

  const [fromName, toMemberSnap, toUser] = await Promise.all([
    memberName(cid, a.from),
    db.doc(`couples/${cid}/members/${a.to}`).get(),
    db.doc(`users/${a.to}`).get(),
  ]);
  const toMember = toMemberSnap.data() || {};
  if (toMember.allowWake === false || isMuted(toMember)) {
    await advance(snap.ref, ['sent'], { status: 'declined', failReason: isMuted(toMember) ? 'paused' : 'wake_off' });
    return;
  }

  const url = await receiptUrl(cid, 'alarms', aid);
  const when = timeLabel(a.fireAt, toUser.get('tz'));
  const result = await pushTo(a.to, a.instant ? {
    title: `${fromName} is waking you up`,
    body: a.label || 'Wake up, sleeping beauty. Tap to say you are awake.',
    sound: 'wake-push.wav', level: 'time-sensitive', thread: 'wake',
    data: { type: 'alarm', instant: '1', cid, id: aid, receipt: url },
  } : {
    title: `${fromName} set a wake-up for you`,
    body: `${when}${a.label ? ` · ${a.label}` : ''}. Open OnlyUs if it does not show as armed.`,
    sound: 'default', level: 'active', thread: 'wake',
    data: { type: 'alarm', instant: '0', cid, id: aid, receipt: url },
  });
  await advance(snap.ref, ['sent'], { status: result });
});

exports.onAlarmUpdated = onDocumentUpdated('couples/{cid}/alarms/{aid}', async (event) => {
  const before = event.data.before.data();
  const after = event.data.after.data();
  if (before.status === after.status) return;
  const { cid, aid } = event.params;

  if (after.status === 'acknowledged') {
    const name = await memberName(cid, after.to);
    await pushTo(after.from, {
      title: `${name} is awake`, body: 'They tapped “I’m Awake”.', sound: 'love-morning.wav', level: 'active', thread: 'wake',
      data: { type: 'awake', cid, id: aid },
    });
  } else if (after.status === 'scheduled' && !after.instant) {
    const name = await memberName(cid, after.to);
    await pushTo(after.from, {
      title: 'Alarm armed', body: `It is set on ${name}’s iPhone and will ring even on Silent.`, level: 'passive', thread: 'wake',
      data: { type: 'alarm_status', cid, id: aid },
    });
  } else if (after.status === 'cancelled') {
    const name = await memberName(cid, after.from);
    await pushTo(after.to, {
      title: 'Wake-up cancelled', body: `${name} cancelled the alarm.`, level: 'passive', thread: 'wake',
      data: { type: 'alarm_cancel', cid, id: aid },
    });
  }
});

// ───────────────────────── delivery receipts ─────────────────────────

/** Called by the receiver's Notification Service Extension the moment a push lands. */
exports.receipt = onRequest({ cors: false }, async (req, res) => {
  const { c: cid, k: kind, i: id, t: token } = req.query;
  if (!cid || !id || !token || !['events', 'alarms'].includes(kind)) { res.status(400).send('bad request'); return; }
  const receipt = await db.doc(`couples/${cid}/receipts/${kind}_${id}`).get();
  const expected = receipt.exists ? receipt.get('token') : null;
  const ok = expected && expected.length === String(token).length
    && crypto.timingSafeEqual(Buffer.from(expected), Buffer.from(String(token)));
  if (!ok) { res.status(403).send('forbidden'); return; }
  await advance(db.doc(`couples/${cid}/${kind}/${id}`), ['sent', 'pushed'], { status: 'delivered', deliveredAt: FieldValue.serverTimestamp() });
  res.status(204).send('');
});
