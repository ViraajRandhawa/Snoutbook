#!/usr/bin/env node
/**
 * Hermetic Firestore rules suite (F015-T9, F002-T5, F003-T7 rules slices).
 *
 * Runs `firestore.rules` against the LOCAL EMULATOR — no network beyond the
 * one-time emulator download, no live project, no seeded prod data, repeatable
 * on every rules change. This is the regression suite TD-CHAT-RULES owed;
 * `tools/probe_chat_rules.js` remains as an occasional smoke test that the
 * DEPLOYED rules match this file.
 *
 * Run via the gate script (starts/stops the emulator around it):
 *
 *   cd tools && npm run test:rules
 *
 * Covers every collection in the M1 access table
 * (docs/02-architecture/security.md#authorization-firestore--storage-rules):
 * dogs + photos, users + blocks, scans, breeds, chatRooms + messages, reports.
 */

const fs = require('node:fs');
const path = require('node:path');
const {
  initializeTestEnvironment,
  assertSucceeds,
  assertFails,
} = require('@firebase/rules-unit-testing');
const {
  collection,
  doc,
  addDoc,
  setDoc,
  getDoc,
  getDocs,
  updateDoc,
  deleteDoc,
  writeBatch,
  serverTimestamp,
} = require('firebase/firestore');

const results = [];

function record(name, passed, detail) {
  results.push({ name, passed, detail });
  console.log(`${passed ? '✅' : '❌'} ${name}`);
  if (!passed && detail) console.log(`      ↳ ${detail}`);
}

/** Asserts an operation is rejected by rules. */
async function expectDenied(name, fn) {
  try {
    await assertFails(fn());
    record(name, true);
  } catch (e) {
    record(name, false, `ALLOWED (or wrong error) — ${e.message || e}`);
  }
}

/** Asserts an operation is allowed, returning its result (or null). */
async function expectAllowed(name, fn) {
  try {
    const out = await assertSucceeds(fn());
    record(name, true);
    return out;
  } catch (e) {
    record(name, false, `DENIED: ${e.message || e}`);
    return null;
  }
}

const ROOM = 'everyone';

async function main() {
  // Under `firebase emulators:exec` the emulator address arrives in the
  // environment; fail loudly if someone runs this bare against nothing.
  const hostPort = process.env.FIRESTORE_EMULATOR_HOST;
  if (!hostPort) {
    console.error(
      'FIRESTORE_EMULATOR_HOST is not set. Run via `npm run test:rules` ' +
        '(firebase emulators:exec), not directly.'
    );
    process.exit(2);
  }
  const [host, port] = hostPort.split(':');

  const testEnv = await initializeTestEnvironment({
    projectId: 'pawid-rules-test',
    firestore: {
      host,
      port: Number(port),
      rules: fs.readFileSync(
        path.join(__dirname, '..', 'firestore.rules'),
        'utf8'
      ),
    },
  });
  await testEnv.clearFirestore();

  // Fixtures the rules read: a seeded room (message create checks the room
  // exists), dogs owned by alice (one already carrying AI output), a breed.
  // Seeded exactly as the Admin SDK would — rules disabled.
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, 'chatRooms', ROOM), {
      name: 'Everyone',
      description: 'seed',
      emoji: '🐾',
      sortOrder: 1,
    });
    await setDoc(doc(db, 'dogs', 'dog-alice'), {
      name: 'Bruno',
      status: 'active',
      sex: 'male',
      ageBand: 'adult',
      earNotch: 'yes',
      registeredBy: 'alice',
      createdAt: serverTimestamp(),
    });
    // Used only by the F-014 de-attribution cases. It gets its own dog because
    // de-attribution is permanent: blanking `registeredBy` on a shared fixture
    // silently breaks every later case that needs alice to still own it (the
    // photo rules `get()` the parent dog to authorize).
    await setDoc(doc(db, 'dogs', 'dog-leaving'), {
      name: 'Kaju',
      status: 'active',
      sex: 'male',
      ageBand: 'adult',
      earNotch: 'no',
      registeredBy: 'alice',
      createdAt: serverTimestamp(),
    });
    await setDoc(doc(db, 'dogs', 'dog-ai'), {
      name: 'Chai',
      status: 'active',
      sex: 'female',
      ageBand: 'adult',
      earNotch: 'unsure',
      registeredBy: 'alice',
      createdAt: serverTimestamp(),
      breedEstimate: {
        top: [{ label: 'indie', confidence: 0.9 }],
        indieOrMix: true,
        modelId: 'megadesc-t-v1',
      },
    });
    await setDoc(doc(db, 'breeds', 'indie'), { name: 'Indie', summary: 'seed' });
    await setDoc(doc(db, 'users', 'bob'), {
      displayName: 'Bob',
      createdAt: serverTimestamp(),
    });
  });

  const alice = testEnv.authenticatedContext('alice').firestore();
  const bob = testEnv.authenticatedContext('bob').firestore();
  const anon = testEnv.unauthenticatedContext().firestore();

  const validDog = (registeredBy) => ({
    name: 'Laddu',
    status: 'active',
    sex: 'female',
    ageBand: 'puppy',
    earNotch: 'no',
    collar: 'no',
    temperamentTags: ['friendly', 'food-loving'],
    notes: 'Lives by the tea stall',
    areaLabel: 'Koramangala 5th block',
    nosePrintStatus: 'captured',
    registeredBy,
    createdAt: serverTimestamp(),
  });

  console.log('\n— Dogs —');
  await expectAllowed('anyone (signed out) can read a dog profile', () =>
    getDoc(doc(anon, 'dogs', 'dog-alice'))
  );
  await expectDenied('signed-out user cannot register a dog', () =>
    addDoc(collection(anon, 'dogs'), validDog(null))
  );
  await expectAllowed('signed-in user can register a valid dog', () =>
    addDoc(collection(bob, 'dogs'), validDog('bob'))
  );
  await expectDenied('cannot register a dog attributed to someone else', () =>
    addDoc(collection(bob, 'dogs'), validDog('alice'))
  );
  await expectDenied('dog without a name rejected', () =>
    addDoc(collection(bob, 'dogs'), { ...validDog('bob'), name: '' })
  );
  await expectDenied('dog name over 40 chars rejected', () =>
    addDoc(collection(bob, 'dogs'), { ...validDog('bob'), name: 'x'.repeat(41) })
  );
  await expectDenied('sex outside the vocab rejected', () =>
    addDoc(collection(bob, 'dogs'), { ...validDog('bob'), sex: 'yes' })
  );
  await expectDenied('temperament tag outside the vocab rejected', () =>
    addDoc(collection(bob, 'dogs'), {
      ...validDog('bob'),
      temperamentTags: ['friendly', 'bitey'],
    })
  );
  await expectDenied('notes over 280 chars rejected', () =>
    addDoc(collection(bob, 'dogs'), { ...validDog('bob'), notes: 'x'.repeat(281) })
  );
  await expectDenied('client cannot write breedEstimate at create (AI-only)', () =>
    addDoc(collection(bob, 'dogs'), {
      ...validDog('bob'),
      breedEstimate: { top: [], indieOrMix: true, modelId: 'forged' },
    })
  );
  await expectDenied('unknown extra field on a dog rejected', () =>
    addDoc(collection(bob, 'dogs'), { ...validDog('bob'), likes: 5 })
  );
  await expectAllowed('dog may carry a coarse geohash-5 home area', () =>
    addDoc(collection(bob, 'dogs'), {
      ...validDog('bob'),
      approxLocation: { geohash: 'tdr1v' },
    })
  );
  // The privacy promise is enforced here or nowhere: rules cannot know a dog was
  // really at a place, but they CAN refuse to store anything finer than a ~4.9 km
  // cell (security.md § location is coarse by construction).
  await expectDenied('a finer-than-geohash-5 location rejected', () =>
    addDoc(collection(bob, 'dogs'), {
      ...validDog('bob'),
      approxLocation: { geohash: 'tdr1vqm7z' },
    })
  );
  await expectDenied('raw coordinates rejected on a dog', () =>
    addDoc(collection(bob, 'dogs'), {
      ...validDog('bob'),
      approxLocation: { geohash: 'tdr1v', lat: 12.9716, lng: 77.5946 },
    })
  );
  await expectDenied('non-map approxLocation rejected', () =>
    addDoc(collection(bob, 'dogs'), { ...validDog('bob'), approxLocation: 'tdr1v' })
  );
  await expectDenied('dog cannot be created pre-archived', () =>
    addDoc(collection(bob, 'dogs'), { ...validDog('bob'), status: 'archived' })
  );
  await expectDenied('backdated createdAt rejected', () =>
    addDoc(collection(bob, 'dogs'), {
      ...validDog('bob'),
      createdAt: new Date(2020, 0, 1),
    })
  );

  await expectAllowed('registrant can edit their dog (with updatedAt)', () =>
    updateDoc(doc(alice, 'dogs', 'dog-alice'), {
      name: 'Bruno Sr.',
      notes: 'Moved to the park gate',
      updatedAt: serverTimestamp(),
    })
  );
  await expectDenied('edit without server updatedAt rejected', () =>
    updateDoc(doc(alice, 'dogs', 'dog-alice'), { name: 'Bruno Jr.' })
  );
  await expectDenied("non-registrant cannot edit someone else's dog", () =>
    updateDoc(doc(bob, 'dogs', 'dog-alice'), {
      name: 'Stolen',
      updatedAt: serverTimestamp(),
    })
  );
  await expectDenied('registrant cannot reassign registeredBy', () =>
    updateDoc(doc(alice, 'dogs', 'dog-alice'), {
      registeredBy: 'bob',
      updatedAt: serverTimestamp(),
    })
  );
  await expectDenied('registrant cannot forge breedEstimate on update', () =>
    updateDoc(doc(alice, 'dogs', 'dog-alice'), {
      breedEstimate: { top: [], indieOrMix: false, modelId: 'forged' },
      updatedAt: serverTimestamp(),
    })
  );

  // --- Account deletion: de-attribution (F-014) -------------------------
  // The leaving registrant may blank their own attribution and nothing else.
  // These four cases are the whole security argument for the separate
  // `validDeattribution` allow: it must be usable for leaving, and useless
  // for anything else.
  await expectDenied("nobody can de-attribute someone else's dog", () =>
    updateDoc(doc(bob, 'dogs', 'dog-leaving'), { registeredBy: '' })
  );
  await expectDenied('de-attribution cannot smuggle another field change', () =>
    updateDoc(doc(alice, 'dogs', 'dog-leaving'), {
      registeredBy: '',
      name: 'Renamed On The Way Out',
    })
  );
  await expectDenied('de-attribution cannot hand the dog to another uid', () =>
    updateDoc(doc(alice, 'dogs', 'dog-leaving'), { registeredBy: 'bob' })
  );
  await expectAllowed('registrant can de-attribute their own dog', () =>
    updateDoc(doc(alice, 'dogs', 'dog-leaving'), { registeredBy: '' })
  );
  // And the consequence, pinned as a test so it cannot be forgotten: the dog
  // is now frozen. Nobody — not even the person who just left — can edit it.
  await expectDenied('a de-attributed dog can no longer be edited', () =>
    updateDoc(doc(alice, 'dogs', 'dog-leaving'), {
      name: 'Back Again',
      updatedAt: serverTimestamp(),
    })
  );
  await expectDenied('registrant cannot alter existing AI breedEstimate', () =>
    updateDoc(doc(alice, 'dogs', 'dog-ai'), {
      breedEstimate: { top: [], indieOrMix: false, modelId: 'tampered' },
      updatedAt: serverTimestamp(),
    })
  );
  await expectAllowed('registrant can archive their dog', () =>
    updateDoc(doc(alice, 'dogs', 'dog-ai'), {
      status: 'archived',
      updatedAt: serverTimestamp(),
    })
  );
  await expectDenied('status outside active|archived rejected', () =>
    updateDoc(doc(alice, 'dogs', 'dog-alice'), {
      status: 'deleted',
      updatedAt: serverTimestamp(),
    })
  );
  await expectDenied('nobody can hard-delete a dog (archive only)', () =>
    deleteDoc(doc(alice, 'dogs', 'dog-alice'))
  );

  console.log('\n— Dog photos —');
  const validPhoto = (uploadedBy) => ({
    type: 'body',
    uploadedBy,
    inlineData: 'aGVsbG8=',
    createdAt: serverTimestamp(),
  });
  await expectAllowed('registrant can add a photo to their dog', () =>
    setDoc(doc(alice, 'dogs', 'dog-alice', 'photos', 'p1'), validPhoto('alice'))
  );
  await expectAllowed(
    'wizard batch (new dog + its photos) commits atomically',
    async () => {
      const batch = writeBatch(alice);
      const dogRef = doc(collection(alice, 'dogs'));
      batch.set(dogRef, validDog('alice'));
      batch.set(
        doc(alice, 'dogs', dogRef.id, 'photos', 'batch-p1'),
        validPhoto('alice')
      );
      batch.set(doc(alice, 'dogs', dogRef.id, 'photos', 'batch-p2'), {
        ...validPhoto('alice'),
        type: 'nose',
      });
      return batch.commit();
    }
  );
  await expectDenied("non-registrant cannot add photos to someone else's dog", () =>
    setDoc(doc(bob, 'dogs', 'dog-alice', 'photos', 'p2'), validPhoto('bob'))
  );
  await expectDenied('photo with client-written embedding rejected (AI-only)', () =>
    setDoc(doc(alice, 'dogs', 'dog-alice', 'photos', 'p3'), {
      ...validPhoto('alice'),
      embedding: [0.1, 0.2],
    })
  );
  await expectDenied('photo type outside body|face|nose rejected', () =>
    setDoc(doc(alice, 'dogs', 'dog-alice', 'photos', 'p4'), {
      ...validPhoto('alice'),
      type: 'selfie',
    })
  );
  await expectDenied('photo with both inlineData and storagePath rejected', () =>
    setDoc(doc(alice, 'dogs', 'dog-alice', 'photos', 'p5'), {
      ...validPhoto('alice'),
      storagePath: 'dogs/dog-alice/photos/p5.jpg',
    })
  );
  await expectAllowed('photos are publicly readable (like the dog)', () =>
    getDoc(doc(anon, 'dogs', 'dog-alice', 'photos', 'p1'))
  );
  await expectDenied('photos are immutable to clients (no updates)', () =>
    updateDoc(doc(alice, 'dogs', 'dog-alice', 'photos', 'p1'), {
      type: 'face',
    })
  );
  await expectDenied("stranger cannot delete a dog's photo", () =>
    deleteDoc(doc(bob, 'dogs', 'dog-alice', 'photos', 'p1'))
  );
  await expectAllowed('registrant can delete their dog photo', () =>
    deleteDoc(doc(alice, 'dogs', 'dog-alice', 'photos', 'p1'))
  );

  console.log('\n— Users —');
  await expectAllowed('user can create their own profile doc', () =>
    setDoc(doc(alice, 'users', 'alice'), {
      displayName: 'Alice',
      createdAt: serverTimestamp(),
    })
  );
  await expectDenied("user cannot create someone else's profile doc", () =>
    setDoc(doc(alice, 'users', 'mallory'), {
      displayName: 'Mallory',
      createdAt: serverTimestamp(),
    })
  );
  await expectDenied('empty displayName rejected', () =>
    setDoc(doc(bob, 'users', 'bob'), {
      displayName: '',
      createdAt: serverTimestamp(),
    })
  );
  await expectDenied('displayName over 40 chars rejected', () =>
    updateDoc(doc(bob, 'users', 'bob'), { displayName: 'x'.repeat(41) })
  );
  await expectDenied('profile doc with extra fields rejected (no email mirror)', () =>
    setDoc(doc(alice, 'users', 'alice'), {
      displayName: 'Alice',
      email: 'alice@example.com',
      createdAt: serverTimestamp(),
    })
  );
  await expectAllowed('signed-in user can read another profile (attribution)', () =>
    getDoc(doc(alice, 'users', 'bob'))
  );
  await expectDenied('signed-out user cannot read profiles', () =>
    getDoc(doc(anon, 'users', 'bob'))
  );
  await expectAllowed('owner can update their displayName', () =>
    updateDoc(doc(alice, 'users', 'alice'), { displayName: 'Alice K' })
  );
  await expectDenied("user cannot update someone else's profile", () =>
    updateDoc(doc(bob, 'users', 'alice'), { displayName: 'Hacked' })
  );

  console.log('\n— Blocks —');
  await expectAllowed('user can block someone (own list)', () =>
    setDoc(doc(bob, 'users', 'bob', 'blocks', 'alice'), {
      createdAt: serverTimestamp(),
    })
  );
  await expectDenied("nobody can read another user's block list", () =>
    getDocs(collection(alice, 'users', 'bob', 'blocks'))
  );
  await expectDenied("nobody can write to another user's block list", () =>
    setDoc(doc(alice, 'users', 'bob', 'blocks', 'someone'), {
      createdAt: serverTimestamp(),
    })
  );
  await expectAllowed('user can unblock (delete from own list)', () =>
    deleteDoc(doc(bob, 'users', 'bob', 'blocks', 'alice'))
  );

  console.log('\n— Scans —');
  const scanA = doc(alice, 'scans', 'scan-1');
  await expectAllowed('user can record their own scan', () =>
    setDoc(scanA, {
      scannedBy: 'alice',
      outcome: 'no_match',
      createdAt: serverTimestamp(),
    })
  );
  await expectDenied("scan attributed to someone else rejected", () =>
    setDoc(doc(alice, 'scans', 'scan-2'), {
      scannedBy: 'bob',
      outcome: 'no_match',
      createdAt: serverTimestamp(),
    })
  );
  await expectAllowed('scanner can read their own scan history', () =>
    getDoc(doc(alice, 'scans', 'scan-1'))
  );
  await expectDenied("scan history is private (stranger read denied)", () =>
    getDoc(doc(bob, 'scans', 'scan-1'))
  );

  console.log('\n— Breeds —');
  await expectAllowed('breed content is publicly readable', () =>
    getDoc(doc(anon, 'breeds', 'indie'))
  );
  await expectDenied('clients cannot write breed content (seeded only)', () =>
    setDoc(doc(alice, 'breeds', 'rogue'), { name: 'Rogue' })
  );

  console.log('\n— Chat rooms & messages —');
  await expectAllowed('signed-in user can read the room list', () =>
    getDocs(collection(alice, 'chatRooms'))
  );
  await expectDenied('signed-out user cannot read rooms (not public)', () =>
    getDocs(collection(anon, 'chatRooms'))
  );
  await expectDenied('client cannot create a room (invariant 6: seeded only)', () =>
    setDoc(doc(alice, 'chatRooms', 'rogue-room'), { name: 'Rogue', sortOrder: 99 })
  );

  const messagesA = collection(alice, 'chatRooms', ROOM, 'messages');
  const good = await expectAllowed('user can post as themselves', () =>
    addDoc(messagesA, {
      body: 'hello from alice',
      authorId: 'alice',
      authorName: 'Alice',
      createdAt: serverTimestamp(),
    })
  );
  await expectDenied('AC5: user CANNOT post as another uid (spoofing)', () =>
    addDoc(messagesA, {
      body: 'forged author',
      authorId: 'bob',
      authorName: 'Bob',
      createdAt: serverTimestamp(),
    })
  );
  await expectDenied('AC5: body over 1000 chars rejected', () =>
    addDoc(messagesA, {
      body: 'x'.repeat(1001),
      authorId: 'alice',
      authorName: 'Alice',
      createdAt: serverTimestamp(),
    })
  );
  await expectDenied('AC5: empty body rejected', () =>
    addDoc(messagesA, {
      body: '',
      authorId: 'alice',
      authorName: 'Alice',
      createdAt: serverTimestamp(),
    })
  );
  await expectDenied('backdating createdAt rejected', () =>
    addDoc(messagesA, {
      body: 'backdated',
      authorId: 'alice',
      authorName: 'Alice',
      createdAt: new Date(2020, 0, 1),
    })
  );
  await expectDenied('unknown extra field rejected (no engagement fields)', () =>
    addDoc(messagesA, {
      body: 'extra',
      authorId: 'alice',
      authorName: 'Alice',
      createdAt: serverTimestamp(),
      likes: 99,
    })
  );
  await expectDenied('posting into a nonexistent room rejected', () =>
    addDoc(collection(alice, 'chatRooms', 'ghost-room', 'messages'), {
      body: 'is anybody there',
      authorId: 'alice',
      authorName: 'Alice',
      createdAt: serverTimestamp(),
    })
  );

  if (good) {
    const msgAlice = doc(alice, 'chatRooms', ROOM, 'messages', good.id);
    const msgBob = doc(bob, 'chatRooms', ROOM, 'messages', good.id);
    await expectDenied("AC5: stranger cannot edit someone else's message", () =>
      updateDoc(msgBob, { body: 'rewritten by bob' })
    );
    await expectDenied("AC5: stranger cannot delete someone else's message", () =>
      deleteDoc(msgBob)
    );
    await expectDenied('author cannot edit their own message (report trail)', () =>
      updateDoc(msgAlice, { body: 'edited by author' })
    );
    await expectDenied('author cannot hard-delete (tombstone only)', () =>
      deleteDoc(msgAlice)
    );
    await expectAllowed('author CAN tombstone their own message', () =>
      updateDoc(msgAlice, { body: '', deletedAt: serverTimestamp() })
    );
    await expectDenied('a tombstone cannot be re-deleted or altered', () =>
      updateDoc(msgAlice, { body: '', deletedAt: serverTimestamp() })
    );
  }

  // --- Account deletion: message de-attribution (F-014) ------------------
  // A leaving author strips their name and leaves the words. Needs its own
  // message: the one above is already a tombstone.
  const leaving = await expectAllowed('a message to de-attribute', () =>
    addDoc(messagesA, {
      body: 'Bruno was by the tea stall again',
      authorId: 'alice',
      authorName: 'Alice',
      createdAt: serverTimestamp(),
    })
  );
  if (leaving) {
    const mineA = doc(alice, 'chatRooms', ROOM, 'messages', leaving.id);
    const mineB = doc(bob, 'chatRooms', ROOM, 'messages', leaving.id);
    await expectDenied("stranger cannot de-attribute someone else's message", () =>
      updateDoc(mineB, { authorId: '', authorName: 'a neighbor' })
    );
    await expectDenied('de-attribution cannot also rewrite the body', () =>
      updateDoc(mineA, {
        authorId: '',
        authorName: 'a neighbor',
        body: 'something else entirely',
      })
    );
    await expectDenied('de-attribution cannot set an arbitrary author name', () =>
      updateDoc(mineA, { authorId: '', authorName: 'Someone Else' })
    );
    await expectAllowed('author CAN de-attribute their own message', () =>
      updateDoc(mineA, { authorId: '', authorName: 'a neighbor' })
    );
    // One-way: with authorId blanked, neither de-attribution nor tombstoning
    // can ever fire on this message again. Stated as a test because it is the
    // reason the deletion copy tells people to delete messages first.
    await expectDenied('a de-attributed message cannot then be tombstoned', () =>
      updateDoc(mineA, { body: '', deletedAt: serverTimestamp() })
    );
  }

  console.log('\n— Reports —');
  const report = await expectAllowed('user can file a report', () =>
    addDoc(collection(bob, 'reports'), {
      reporterId: 'bob',
      roomId: ROOM,
      messageId: 'msg-1',
      authorId: 'alice',
      bodySnapshot: 'snapshot',
      reason: 'harassment',
      createdAt: serverTimestamp(),
    })
  );
  await expectDenied('report with a forged reporterId rejected', () =>
    addDoc(collection(bob, 'reports'), {
      reporterId: 'alice',
      roomId: ROOM,
      messageId: 'msg-1',
      bodySnapshot: 'snapshot',
      reason: 'spam',
      createdAt: serverTimestamp(),
    })
  );
  await expectDenied('report with an invalid reason rejected', () =>
    addDoc(collection(bob, 'reports'), {
      reporterId: 'bob',
      roomId: ROOM,
      messageId: 'msg-1',
      bodySnapshot: 'snapshot',
      reason: 'because-i-said-so',
      createdAt: serverTimestamp(),
    })
  );
  await expectDenied('AC3: NOBODY can list reports (not even the reporter)', () =>
    getDocs(collection(bob, 'reports'))
  );
  if (report) {
    const reportRef = doc(bob, 'reports', report.id);
    await expectDenied('AC3: reporter cannot re-read their own report', () =>
      getDoc(reportRef)
    );
    await expectDenied('reporter cannot amend a filed report', () =>
      updateDoc(reportRef, { reason: 'spam' })
    );
    await expectDenied('reporter cannot retract a filed report', () =>
      deleteDoc(reportRef)
    );
  }

  console.log('\n— Everything else —');
  await expectDenied('undeclared collections are closed', () =>
    setDoc(doc(alice, 'shadow', 'doc'), { anything: true })
  );

  await testEnv.cleanup();

  const failed = results.filter((r) => !r.passed);
  console.log('─'.repeat(52));
  console.log(`${results.length - failed.length}/${results.length} checks passed`);
  if (failed.length) {
    console.log('\nFAILED:');
    for (const f of failed) console.log(`  • ${f.name} — ${f.detail}`);
    process.exit(1);
  }
  console.log('firestore.rules behaves as specified.');
  process.exit(0);
}

main().catch((e) => {
  console.error('Rules suite crashed:', e);
  process.exit(1);
});
