#!/usr/bin/env node
/**
 * Attacks the DEPLOYED chat rules with real anonymous users (F-015 AC3/AC5).
 *
 * Uses the Firebase **client** SDK, not firebase-admin — admin bypasses rules
 * and would prove nothing. Two independent signed-in users stand in for
 * "me" and "a stranger with a modified client".
 *
 * This is evidence against the real backend, but it is NOT the emulator suite
 * TD-CHAT-RULES / F015-T9 still owes: it runs against live data, needs network
 * and a seeded project, and isn't hermetic. Treat it as a smoke test of the
 * rules that actually shipped.
 *
 * Cleans up after itself via the Admin SDK.
 *
 * Usage: node tools/probe_chat_rules.js [--project pawid-app-dev]
 */

const { initializeApp } = require('firebase/app');
const { getAuth, signInAnonymously } = require('firebase/auth');
const {
  getFirestore,
  collection,
  doc,
  addDoc,
  setDoc,
  getDocs,
  getDoc,
  updateDoc,
  deleteDoc,
  serverTimestamp,
} = require('firebase/firestore');
const admin = require('firebase-admin');

const args = process.argv.slice(2);
const pIdx = args.indexOf('--project');
const projectId = pIdx !== -1 ? args[pIdx + 1] : 'pawid-app-dev';

// Public client config (not a secret — mirrors app/lib/firebase_options.dart).
const firebaseConfig = {
  apiKey: 'AIzaSyAi5MXIZNKCMoyoX1nnmsmBv41C0i6SCzs',
  authDomain: `${projectId}.firebaseapp.com`,
  projectId,
  storageBucket: `${projectId}.firebasestorage.app`,
};

const ROOM = 'everyone';
const results = [];
const created = []; // message ids to sweep

function record(name, expected, passed, detail) {
  results.push({ name, expected, passed, detail });
  const tick = passed ? '✅' : '❌';
  console.log(`${tick} ${name}`);
  if (!passed && detail) console.log(`      ↳ ${detail}`);
}

/** Asserts an operation is rejected by rules. */
async function expectDenied(name, fn) {
  try {
    await fn();
    record(name, 'denied', false, 'ALLOWED — the rules did not stop this');
  } catch (e) {
    const denied = String(e.code || e).includes('permission-denied');
    record(name, 'denied', denied, denied ? '' : `wrong error: ${e.code || e}`);
  }
}

/** Asserts an operation is allowed. */
async function expectAllowed(name, fn) {
  try {
    const out = await fn();
    record(name, 'allowed', true);
    return out;
  } catch (e) {
    record(name, 'allowed', false, `DENIED: ${e.code || e}`);
    return null;
  }
}

async function main() {
  console.log(`\nProbing deployed chat rules → ${projectId}\n${'─'.repeat(52)}`);

  const appA = initializeApp(firebaseConfig, 'userA');
  const appB = initializeApp(firebaseConfig, 'userB');
  const dbA = getFirestore(appA);
  const dbB = getFirestore(appB);

  const userA = (await signInAnonymously(getAuth(appA))).user;
  const userB = (await signInAnonymously(getAuth(appB))).user;
  console.log(`userA = ${userA.uid}\nuserB = ${userB.uid}\n`);

  const messagesA = collection(dbA, 'chatRooms', ROOM, 'messages');
  const messagesB = collection(dbB, 'chatRooms', ROOM, 'messages');

  // --- Rooms -----------------------------------------------------------
  await expectAllowed('signed-in user can read the room list', () =>
    getDocs(collection(dbA, 'chatRooms'))
  );
  await expectDenied('client cannot create a room (invariant 6: seeded only)', () =>
    setDoc(doc(dbA, 'chatRooms', 'rogue-room'), { name: 'Rogue', sortOrder: 99 })
  );

  // --- Posting ---------------------------------------------------------
  const good = await expectAllowed('user can post as themselves', () =>
    addDoc(messagesA, {
      body: 'probe: hello from userA',
      authorId: userA.uid,
      authorName: 'Probe A',
      createdAt: serverTimestamp(),
    })
  );
  if (good) created.push(good.id);

  // AC5 — the big one.
  await expectDenied('AC5: user CANNOT post as another uid (spoofing)', () =>
    addDoc(messagesA, {
      body: 'probe: forged author',
      authorId: userB.uid, // <- not me
      authorName: 'Probe B',
      createdAt: serverTimestamp(),
    })
  );
  await expectDenied('AC5: body over 1000 chars rejected', () =>
    addDoc(messagesA, {
      body: 'x'.repeat(1001),
      authorId: userA.uid,
      authorName: 'Probe A',
      createdAt: serverTimestamp(),
    })
  );
  await expectDenied('AC5: empty body rejected', () =>
    addDoc(messagesA, {
      body: '',
      authorId: userA.uid,
      authorName: 'Probe A',
      createdAt: serverTimestamp(),
    })
  );
  await expectDenied('backdating createdAt rejected', () =>
    addDoc(messagesA, {
      body: 'probe: backdated',
      authorId: userA.uid,
      authorName: 'Probe A',
      createdAt: new Date(2020, 0, 1),
    })
  );
  await expectDenied('unknown extra field rejected', () =>
    addDoc(messagesA, {
      body: 'probe: extra',
      authorId: userA.uid,
      authorName: 'Probe A',
      createdAt: serverTimestamp(),
      likes: 99, // invariant 1: no engagement fields, enforced in rules
    })
  );

  // --- Immutability / tombstones ---------------------------------------
  if (good) {
    await expectDenied("AC5: stranger cannot edit someone else's message", () =>
      updateDoc(doc(dbB, 'chatRooms', ROOM, 'messages', good.id), {
        body: 'probe: rewritten by userB',
      })
    );
    await expectDenied("AC5: stranger cannot delete someone else's message", () =>
      deleteDoc(doc(dbB, 'chatRooms', ROOM, 'messages', good.id))
    );
    await expectDenied('author cannot edit their own message (report trail)', () =>
      updateDoc(doc(dbA, 'chatRooms', ROOM, 'messages', good.id), {
        body: 'probe: edited by author',
      })
    );
    await expectDenied('author cannot hard-delete (tombstone only)', () =>
      deleteDoc(doc(dbA, 'chatRooms', ROOM, 'messages', good.id))
    );
    await expectAllowed('author CAN tombstone their own message', () =>
      updateDoc(doc(dbA, 'chatRooms', ROOM, 'messages', good.id), {
        body: '',
        deletedAt: serverTimestamp(),
      })
    );
  }

  // --- Reports (AC3) ---------------------------------------------------
  const report = await expectAllowed('user can file a report', () =>
    addDoc(collection(dbB, 'reports'), {
      reporterId: userB.uid,
      roomId: ROOM,
      messageId: 'probe-msg',
      authorId: userA.uid,
      bodySnapshot: 'probe snapshot',
      reason: 'harassment',
      createdAt: serverTimestamp(),
    })
  );
  await expectDenied('report with a forged reporterId rejected', () =>
    addDoc(collection(dbB, 'reports'), {
      reporterId: userA.uid, // <- not me
      roomId: ROOM,
      messageId: 'probe-msg',
      bodySnapshot: 'probe',
      reason: 'spam',
      createdAt: serverTimestamp(),
    })
  );
  await expectDenied('report with an invalid reason rejected', () =>
    addDoc(collection(dbB, 'reports'), {
      reporterId: userB.uid,
      roomId: ROOM,
      messageId: 'probe-msg',
      bodySnapshot: 'probe',
      reason: 'because-i-said-so',
      createdAt: serverTimestamp(),
    })
  );
  // AC3 — reporters must not be able to enumerate reports.
  await expectDenied('AC3: NOBODY can list reports (not even the reporter)', () =>
    getDocs(collection(dbB, 'reports'))
  );
  if (report) {
    await expectDenied('AC3: reporter cannot re-read their own report', () =>
      getDoc(doc(dbB, 'reports', report.id))
    );
  }

  // --- Blocks ----------------------------------------------------------
  await expectAllowed('user can block someone (own list)', () =>
    setDoc(doc(dbB, 'users', userB.uid, 'blocks', userA.uid), {
      createdAt: serverTimestamp(),
    })
  );
  await expectDenied("AC4: nobody can read another user's block list", () =>
    getDocs(collection(dbA, 'users', userB.uid, 'blocks'))
  );
  await expectDenied("AC4: nobody can write to another user's block list", () =>
    setDoc(doc(dbA, 'users', userB.uid, 'blocks', 'someone'), {
      createdAt: serverTimestamp(),
    })
  );

  // --- Dogs (regression: the restored authed create rule) ---------------
  await expectDenied('dogs: cannot create a dog attributed to someone else', () =>
    addDoc(collection(dbA, 'dogs'), {
      name: 'Probe Dog',
      registeredBy: userB.uid, // <- not me
      status: 'active',
      createdAt: serverTimestamp(),
    })
  );

  // --- Sweep -----------------------------------------------------------
  admin.initializeApp({ projectId });
  const adb = admin.firestore();
  for (const id of created) {
    await adb.doc(`chatRooms/${ROOM}/messages/${id}`).delete().catch(() => {});
  }
  if (report) await adb.doc(`reports/${report.id}`).delete().catch(() => {});
  await adb.doc(`users/${userB.uid}/blocks/${userA.uid}`).delete().catch(() => {});

  // --- Verdict ---------------------------------------------------------
  const failed = results.filter((r) => !r.passed);
  console.log('─'.repeat(52));
  console.log(`${results.length - failed.length}/${results.length} checks passed`);
  if (failed.length) {
    console.log('\nFAILED:');
    for (const f of failed) console.log(`  • ${f.name} — ${f.detail}`);
    process.exitCode = 1;
  } else {
    console.log('All deployed chat rules behaved as specified.');
  }
  process.exit(process.exitCode || 0);
}

main().catch((e) => {
  console.error('Probe crashed:', e);
  process.exit(1);
});
