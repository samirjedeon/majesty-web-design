const { initializeTestEnvironment, assertFails, assertSucceeds } = require('@firebase/rules-unit-testing');
const { doc, getDoc, setDoc, updateDoc, deleteDoc, serverTimestamp, Timestamp, collection, addDoc, getDocs } = require('firebase/firestore');
const fs = require('fs');

(async () => {
  const env = await initializeTestEnvironment({
    projectId: 'demo-onlyus',
    firestore: { rules: fs.readFileSync(require('path').join(__dirname, '..', 'firestore.rules'), 'utf8'), host: '127.0.0.1', port: 8080 },
  });
  let pass = 0, fail = 0;
  const check = async (name, p) => { try { await p; pass++; console.log('ok   ', name); } catch (e) { fail++; console.log('FAIL ', name, '-', (e.message || '').split('\n')[0]); } };

  // Seed: Samir + Maryana are a couple; Eve is a signed-in stranger; Pat is pending on another couple.
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, 'couples/c1'), { members: ['samir', 'maryana'], createdBy: 'samir', inviteCode: 'ABCD2345', pendingUid: null, meetDate: null, meetTitle: '' });
    await setDoc(doc(db, 'couples/c1/members/samir'), { name: 'Samir', allowWake: true });
    await setDoc(doc(db, 'couples/c1/members/maryana'), { name: 'Maryana', allowWake: true });
    await setDoc(doc(db, 'couples/c2'), { members: ['eve'], createdBy: 'eve', inviteCode: 'ZZZZ2222', pendingUid: 'pat' });
    await setDoc(doc(db, 'users/samir'), { name: 'Samir', coupleId: 'c1', fcmToken: 't' });
    await setDoc(doc(db, 'invites/ABCD2345'), { coupleId: 'c1' });
    await setDoc(doc(db, 'couples/c1/events/e1'), { type: 'love', kind: 'kiss', from: 'samir', to: 'maryana', status: 'pushed' });
    await setDoc(doc(db, 'couples/c1/alarms/a1'), { from: 'samir', to: 'maryana', status: 'pushed', instant: false, fireAt: Timestamp.now() });
    await setDoc(doc(db, 'couples/c1/alarms/a2'), { from: 'samir', to: 'maryana', status: 'acknowledged', instant: false, fireAt: Timestamp.now() });
    await setDoc(doc(db, 'couples/c1/memories/m1'), { by: 'samir', path: 'x', caption: '' });
    await setDoc(doc(db, 'couples/c1/voiceNotes/v1'), { by: 'samir', path: 'x', duration: 3 });
    await setDoc(doc(db, 'couples/c1/receipts/events_e1'), { token: 'secret' });
  });

  const samir = env.authenticatedContext('samir').firestore();
  const maryana = env.authenticatedContext('maryana').firestore();
  const eve = env.authenticatedContext('eve').firestore();
  const pat = env.authenticatedContext('pat').firestore();
  const anon = env.unauthenticatedContext().firestore();
  const ev = (o) => ({ type: 'love', kind: 'kiss', from: 'samir', to: 'maryana', status: 'sent', createdAt: serverTimestamp(), ...o });
  const al = (o) => ({ from: 'samir', to: 'maryana', status: 'sent', createdAt: serverTimestamp(), fireAt: Timestamp.now(), instant: false, label: '', sound: 'alarm-sunrise.wav', ...o });

  // Couple document
  await check('member reads couple', assertSucceeds(getDoc(doc(samir, 'couples/c1'))));
  await check('stranger cannot read couple', assertFails(getDoc(doc(eve, 'couples/c1'))));
  await check('signed-out cannot read couple', assertFails(getDoc(doc(anon, 'couples/c1'))));
  await check('pending joiner can read the couple they asked to join', assertSucceeds(getDoc(doc(pat, 'couples/c2'))));
  await check('pending joiner cannot read its events', assertFails(getDocs(collection(pat, 'couples/c2/events'))));
  await check('member sets countdown', assertSucceeds(updateDoc(doc(samir, 'couples/c1'), { meetDate: Timestamp.now(), meetTitle: 'Airport' })));
  await check('member cannot add a third person', assertFails(updateDoc(doc(samir, 'couples/c1'), { members: ['samir', 'maryana', 'eve'] })));
  await check('stranger cannot add themselves', assertFails(updateDoc(doc(eve, 'couples/c1'), { members: ['samir', 'maryana', 'eve'] })));
  await check('client cannot create a couple', assertFails(setDoc(doc(eve, 'couples/c9'), { members: ['eve', 'maryana'] })));
  await check('client cannot delete a couple', assertFails(deleteDoc(doc(samir, 'couples/c1'))));
  await check('invites unreadable', assertFails(getDoc(doc(samir, 'invites/ABCD2345'))));
  await check('receipt tokens unreadable', assertFails(getDoc(doc(samir, 'couples/c1/receipts/events_e1'))));

  // Users
  await check('read own user doc', assertSucceeds(getDoc(doc(samir, 'users/samir'))));
  await check('cannot read partner user doc (push token)', assertFails(getDoc(doc(maryana, 'users/samir'))));
  await check('update own name/token', assertSucceeds(updateDoc(doc(samir, 'users/samir'), { name: 'Sam', fcmToken: 'n' })));
  await check('cannot set own coupleId', assertFails(updateDoc(doc(samir, 'users/samir'), { coupleId: 'c2' })));
  await check('new user creates own doc', assertSucceeds(setDoc(doc(eve, 'users/eve'), { name: 'Eve', tz: 'UTC', updatedAt: serverTimestamp() }, { merge: true })));
  await check('new user cannot self-assign couple', assertFails(setDoc(doc(pat, 'users/pat'), { name: 'Pat', coupleId: 'c1' })));

  // Members / permission controls
  await check('partner reads my profile', assertSucceeds(getDoc(doc(maryana, 'couples/c1/members/samir'))));
  await check('I update my own limits', assertSucceeds(setDoc(doc(maryana, 'couples/c1/members/maryana'), { name: 'Maryana', photoVersion: 1, mutedUntil: null, allowWake: false, quietLove: true, allowHeartbeat: true, updatedAt: serverTimestamp() })));
  await check("cannot change partner's limits", assertFails(setDoc(doc(samir, 'couples/c1/members/maryana'), { name: 'Maryana', allowWake: true })));
  await check('stranger cannot read members', assertFails(getDoc(doc(eve, 'couples/c1/members/samir'))));

  // Events
  await check('send love to partner', assertSucceeds(addDoc(collection(samir, 'couples/c1/events'), ev({}))));
  await check('heartbeat without kind', assertSucceeds(addDoc(collection(samir, 'couples/c1/events'), { type: 'heartbeat', from: 'samir', to: 'maryana', status: 'sent', createdAt: serverTimestamp() })));
  await check('cannot forge sender', assertFails(addDoc(collection(samir, 'couples/c1/events'), ev({ from: 'maryana', to: 'samir' }))));
  await check('cannot send to outsider', assertFails(addDoc(collection(samir, 'couples/c1/events'), ev({ to: 'eve' }))));
  await check('cannot pre-mark as delivered', assertFails(addDoc(collection(samir, 'couples/c1/events'), ev({ status: 'delivered' }))));
  await check('cannot backdate', assertFails(addDoc(collection(samir, 'couples/c1/events'), ev({ createdAt: Timestamp.fromMillis(0) }))));
  await check('stranger cannot send', assertFails(addDoc(collection(eve, 'couples/c1/events'), ev({ from: 'eve' }))));
  await check('stranger cannot read history', assertFails(getDocs(collection(eve, 'couples/c1/events'))));
  await check('receiver marks seen', assertSucceeds(updateDoc(doc(maryana, 'couples/c1/events/e1'), { status: 'seen', seenAt: serverTimestamp() })));
  await check('sender cannot mark own event seen', assertFails(updateDoc(doc(samir, 'couples/c1/events/e1'), { status: 'seen' })));
  await check('history cannot be deleted', assertFails(deleteDoc(doc(samir, 'couples/c1/events/e1'))));

  // Alarms
  await check('set alarm for partner', assertSucceeds(setDoc(doc(samir, 'couples/c1/alarms/n1'), al({}))));
  await check('alarm with voice path', assertSucceeds(setDoc(doc(samir, 'couples/c1/alarms/n2'), al({ sound: 'voice', voicePath: 'couples/c1/alarmVoices/n2.wav' }))));
  await check('cannot set alarm for self-as-partner forge', assertFails(setDoc(doc(samir, 'couples/c1/alarms/n3'), al({ from: 'maryana', to: 'samir' }))));
  await check('stranger cannot set alarm', assertFails(setDoc(doc(eve, 'couples/c1/alarms/n4'), al({ from: 'eve' }))));
  await check('receiver reports scheduled', assertSucceeds(updateDoc(doc(maryana, 'couples/c1/alarms/a1'), { status: 'scheduled', scheduledAt: serverTimestamp() })));
  await check('receiver acknowledges', assertSucceeds(updateDoc(doc(maryana, 'couples/c1/alarms/a1'), { status: 'acknowledged', ackAt: serverTimestamp() })));
  await check('sender cannot fake acknowledgement', assertFails(updateDoc(doc(samir, 'couples/c1/alarms/n1'), { status: 'acknowledged' })));
  await check('receiver cannot change the time', assertFails(updateDoc(doc(maryana, 'couples/c1/alarms/n1'), { fireAt: Timestamp.now() })));
  await check('sender cancels own alarm', assertSucceeds(updateDoc(doc(samir, 'couples/c1/alarms/n1'), { status: 'cancelled', cancelledAt: serverTimestamp() })));
  await check('sender cannot cancel an acknowledged alarm', assertFails(updateDoc(doc(samir, 'couples/c1/alarms/a2'), { status: 'cancelled' })));

  // Memories, voice notes, notes, live
  await check('add memory', assertSucceeds(setDoc(doc(maryana, 'couples/c1/memories/m2'), { by: 'maryana', path: 'p', caption: '', createdAt: serverTimestamp() })));
  await check("cannot delete partner's memory", assertFails(deleteDoc(doc(maryana, 'couples/c1/memories/m1'))));
  await check('delete own memory', assertSucceeds(deleteDoc(doc(samir, 'couples/c1/memories/m1'))));
  await check('stranger cannot read memories', assertFails(getDocs(collection(eve, 'couples/c1/memories'))));
  await check('listener marks voice note played', assertSucceeds(updateDoc(doc(maryana, 'couples/c1/voiceNotes/v1'), { playedAt: serverTimestamp() })));
  await check('author cannot mark own note played', assertFails(updateDoc(doc(samir, 'couples/c1/voiceNotes/v1'), { playedAt: serverTimestamp() })));
  await check('write daily note', assertSucceeds(setDoc(doc(samir, 'couples/c1/notes/2026-12-28_samir'), { by: 'samir', text: 'hi', day: '2026-12-28', updatedAt: serverTimestamp() })));
  await check("cannot write note under partner's id", assertFails(setDoc(doc(samir, 'couples/c1/notes/2026-12-28_maryana'), { by: 'samir', text: 'hi', day: '2026-12-28' })));
  await check('write own presence', assertSucceeds(setDoc(doc(samir, 'couples/c1/live/samir'), { holding: true, active: true, seen: serverTimestamp() })));
  await check("cannot write partner's presence", assertFails(setDoc(doc(samir, 'couples/c1/live/maryana'), { holding: true })));
  await check('partner reads presence', assertSucceeds(getDoc(doc(maryana, 'couples/c1/live/samir'))));
  await check('stranger cannot read presence', assertFails(getDoc(doc(eve, 'couples/c1/live/samir'))));

  await env.cleanup();
  console.log(`\n${pass} passed, ${fail} failed`);
  process.exit(fail ? 1 : 0);
})().catch((e) => { console.error(e); process.exit(1); });
