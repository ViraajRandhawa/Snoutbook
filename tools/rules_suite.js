#!/usr/bin/env node
/**
 * Hermetic Firestore rules suite (F002-T5, F003-T7, F-014, F-016 rules slices).
 *
 * Runs `firestore.rules` against the LOCAL EMULATOR — no network beyond the
 * one-time emulator download, no live project, no seeded prod data, repeatable
 * on every rules change. CI runs it on every PR that touches firestore.rules
 * or tools/ (.github/workflows/rules.yml).
 *
 * Run via the gate script (starts/stops the emulator around it):
 *
 *   cd tools && npm run test:rules
 *
 * Covers every collection in the M1 access table
 * (docs/02-architecture/security.md#authorization-firestore--storage-rules):
 * dogs + photos + comments, users + blocks + private consent, scans, breeds,
 * reports.
 */

const crypto = require('node:crypto');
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
  deleteField,
  writeBatch,
  query,
  where,
  collectionGroup,
  serverTimestamp,
  Timestamp,
  Bytes,
  limit,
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

  // Fixtures the rules read: dogs owned by alice (one already carrying AI
  // output; comment and report create check the dog exists), a breed.
  // Seeded exactly as the Admin SDK would — rules disabled.
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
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
  const frame = {
    primaryPhotoId: 'p1',
    keyPhotoCrop: { x: 0.125, y: 0, w: 0.75, h: 1 },
    keyPhotoFocus: { x: 0.5, y: 0.5 },
  };
  await expectAllowed('dog may carry a key photo frame', () =>
    addDoc(collection(bob, 'dogs'), { ...validDog('bob'), ...frame })
  );
  await expectDenied('key photo crop outside the photo rejected', () =>
    addDoc(collection(bob, 'dogs'), {
      ...validDog('bob'),
      ...frame,
      keyPhotoCrop: { x: 0.5, y: 0, w: 1.5, h: 1 },
    })
  );
  await expectDenied('key photo crop of zero size rejected', () =>
    addDoc(collection(bob, 'dogs'), {
      ...validDog('bob'),
      ...frame,
      keyPhotoCrop: { x: 0, y: 0, w: 0, h: 1 },
    })
  );
  await expectDenied('key photo crop with a missing or extra key rejected', () =>
    addDoc(collection(bob, 'dogs'), {
      ...validDog('bob'),
      ...frame,
      keyPhotoCrop: { x: 0, y: 0, w: 1, h: 1, z: 2 },
    })
  );
  await expectDenied('key photo focus as text rejected', () =>
    addDoc(collection(bob, 'dogs'), {
      ...validDog('bob'),
      ...frame,
      keyPhotoFocus: { x: '0.5', y: 0.5 },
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
  await expectDenied('archiving without the removal clock is refused', () =>
    updateDoc(doc(alice, 'dogs', 'dog-ai'), {
      status: 'archived',
      updatedAt: serverTimestamp(),
    })
  );
  await expectAllowed('registrant can archive their dog, stamping archivedAt', () =>
    updateDoc(doc(alice, 'dogs', 'dog-ai'), {
      status: 'archived',
      archivedAt: serverTimestamp(),
      updatedAt: serverTimestamp(),
    })
  );
  await expectDenied('an archived dog cannot reset its removal clock', () =>
    updateDoc(doc(alice, 'dogs', 'dog-ai'), {
      archivedAt: serverTimestamp(),
      updatedAt: serverTimestamp(),
    })
  );
  await expectDenied('a restored dog cannot keep archivedAt', () =>
    updateDoc(doc(alice, 'dogs', 'dog-ai'), {
      status: 'active',
      updatedAt: serverTimestamp(),
    })
  );
  await expectDenied('an active dog cannot carry archivedAt', () =>
    updateDoc(doc(alice, 'dogs', 'dog-alice'), {
      archivedAt: serverTimestamp(),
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
  await expectDenied("a stranger cannot archive someone else's dog", () =>
    updateDoc(doc(bob, 'dogs', 'dog-alice'), {
      status: 'archived',
      archivedAt: serverTimestamp(),
      updatedAt: serverTimestamp(),
    })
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
  await expectAllowed('a new photo may carry its frame', () =>
    setDoc(doc(alice, 'dogs', 'dog-alice', 'photos', 'p6'), {
      ...validPhoto('alice'),
      crop: { x: 0, y: 0.125, w: 1, h: 0.75 },
    })
  );
  await expectDenied('a photo frame outside 0..1 rejected', () =>
    setDoc(doc(alice, 'dogs', 'dog-alice', 'photos', 'p7'), {
      ...validPhoto('alice'),
      crop: { x: 0, y: 0, w: 1.5, h: 0.75 },
    })
  );
  await expectAllowed('registrant re-frames a photo (crop only)', () =>
    updateDoc(doc(alice, 'dogs', 'dog-alice', 'photos', 'p1'), {
      crop: { x: 0.1, y: 0, w: 0.75, h: 1 },
    })
  );
  await expectDenied('re-framing cannot change anything else', () =>
    updateDoc(doc(alice, 'dogs', 'dog-alice', 'photos', 'p1'), {
      crop: { x: 0, y: 0, w: 0.75, h: 1 },
      uploadedBy: 'bob',
    })
  );
  await expectDenied("stranger cannot re-frame someone else's photo", () =>
    updateDoc(doc(bob, 'dogs', 'dog-alice', 'photos', 'p1'), {
      crop: { x: 0, y: 0, w: 0.75, h: 1 },
    })
  );
  await expectDenied('a frame missing a side rejected', () =>
    updateDoc(doc(alice, 'dogs', 'dog-alice', 'photos', 'p1'), {
      crop: { x: 0, y: 0, w: 0.75 },
    })
  );

  // Account deletion takes the uploader's id off their photos (ADR-0043).
  const p6 = (db) => doc(db, 'dogs', 'dog-alice', 'photos', 'p6');
  await expectDenied("nobody clears someone else's uploadedBy", () =>
    updateDoc(p6(bob), { uploadedBy: '' })
  );
  await expectDenied('signed-out cannot clear uploadedBy', () =>
    updateDoc(p6(anon), { uploadedBy: '' })
  );
  await expectDenied('uploadedBy cannot be handed to another uid', () =>
    updateDoc(p6(alice), { uploadedBy: 'bob' })
  );
  await expectDenied('clearing uploadedBy cannot smuggle another change', () =>
    updateDoc(p6(alice), { uploadedBy: '', type: 'nose' })
  );
  await expectAllowed('the uploader clears their own uploadedBy', () =>
    updateDoc(p6(alice), { uploadedBy: '' })
  );
  await expectDenied('an empty uploadedBy cannot be claimed', () =>
    updateDoc(p6(bob), { uploadedBy: 'bob' })
  );
  await expectDenied('an empty uploadedBy cannot be taken back', () =>
    updateDoc(p6(alice), { uploadedBy: 'alice' })
  );
  await expectDenied('an empty uploadedBy lets nobody re-frame', () =>
    updateDoc(p6(bob), { crop: { x: 0, y: 0, w: 0.75, h: 1 } })
  );
  await expectDenied('an empty uploadedBy lets nobody delete', () =>
    deleteDoc(p6(bob))
  );
  await expectAllowed('the registrant can still re-frame after it', () =>
    updateDoc(p6(alice), { crop: { x: 0.1, y: 0, w: 0.75, h: 1 } })
  );
  await expectDenied('a new photo cannot start with an empty uploadedBy', () =>
    setDoc(doc(alice, 'dogs', 'dog-alice', 'photos', 'p8'), validPhoto(''))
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

  console.log('\n— Private consent (18+) —');
  const consentB = doc(bob, 'users', 'bob', 'private', 'consent');
  await expectAllowed('owner can record their 18+ confirmation', () =>
    setDoc(consentB, { adultConfirmedAt: serverTimestamp() })
  );
  await expectAllowed('owner can read their own confirmation', () =>
    getDoc(consentB)
  );
  await expectDenied("nobody can read another user's confirmation", () =>
    getDoc(doc(alice, 'users', 'bob', 'private', 'consent'))
  );
  await expectDenied('signed-out user cannot read a confirmation', () =>
    getDoc(doc(anon, 'users', 'bob', 'private', 'consent'))
  );
  await expectDenied('a confirmation cannot be changed once made', () =>
    setDoc(consentB, { adultConfirmedAt: serverTimestamp() })
  );
  await expectDenied("nobody can confirm for someone else", () =>
    setDoc(doc(alice, 'users', 'bob', 'private', 'consent'), {
      adultConfirmedAt: serverTimestamp(),
    })
  );
  await expectDenied('a backdated confirmation rejected', () =>
    setDoc(doc(alice, 'users', 'alice', 'private', 'consent'), {
      adultConfirmedAt: new Date('2020-01-01'),
    })
  );
  await expectDenied('a confirmation with an extra field rejected', () =>
    setDoc(doc(alice, 'users', 'alice', 'private', 'consent'), {
      adultConfirmedAt: serverTimestamp(),
      birthYear: 1990,
    })
  );
  await expectDenied('only the consent doc may be created under private/', () =>
    setDoc(doc(alice, 'users', 'alice', 'private', 'notes'), {
      adultConfirmedAt: serverTimestamp(),
    })
  );
  await expectAllowed('owner can delete their confirmation (account deletion)', () =>
    deleteDoc(consentB)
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

  console.log('\n— Chat is gone (ADR-0021) —');
  await expectDenied('old chat rooms are closed to reads', () =>
    getDocs(collection(alice, 'chatRooms'))
  );
  await expectDenied('old chat rooms are closed to new messages', () =>
    addDoc(collection(alice, 'chatRooms', 'everyone', 'messages'), {
      body: 'hello?',
      authorId: 'alice',
      authorName: 'Alice',
      createdAt: serverTimestamp(),
    })
  );

  console.log('\n— Comments —');
  const newComment = (over = {}) => ({
    body: 'Bruno was by the tea stall again',
    authorId: 'alice',
    authorName: 'Alice',
    createdAt: serverTimestamp(),
    ...over,
  });
  const commentsA = collection(alice, 'dogs', 'dog-alice', 'comments');
  const commentsB = collection(bob, 'dogs', 'dog-alice', 'comments');

  const good = await expectAllowed('user can comment as themselves', () =>
    addDoc(commentsA, newComment())
  );
  await expectAllowed("anyone signed in can comment on someone else's dog", () =>
    addDoc(commentsB, newComment({ authorId: 'bob', authorName: 'Bob', body: 'Saw him too' }))
  );
  await expectAllowed('a 500-character comment is accepted', () =>
    addDoc(commentsA, newComment({ body: 'x'.repeat(500) }))
  );
  await expectDenied('user CANNOT comment as another uid (spoofing)', () =>
    addDoc(commentsA, newComment({ authorId: 'bob', authorName: 'Bob' }))
  );
  await expectDenied('nobody can comment on an archived dog', () =>
    addDoc(collection(bob, 'dogs', 'dog-ai', 'comments'),
      newComment({ authorId: 'bob', authorName: 'Bob' }))
  );
  await expectDenied('signed-out user cannot comment', () =>
    addDoc(collection(anon, 'dogs', 'dog-alice', 'comments'), newComment())
  );
  await expectDenied('a 501-character comment is rejected', () =>
    addDoc(commentsA, newComment({ body: 'x'.repeat(501) }))
  );
  await expectDenied('empty comment rejected', () =>
    addDoc(commentsA, newComment({ body: '' }))
  );
  await expectDenied('whitespace-only comment rejected', () =>
    addDoc(commentsA, newComment({ body: '   \n ' }))
  );
  await expectDenied('empty author name rejected', () =>
    addDoc(commentsA, newComment({ authorName: '' }))
  );
  await expectDenied('backdating createdAt rejected', () =>
    addDoc(commentsA, newComment({ createdAt: new Date(2020, 0, 1) }))
  );
  await expectDenied('unknown extra field rejected (no likes, no replies)', () =>
    addDoc(commentsA, newComment({ likes: 99 }))
  );
  await expectDenied('a comment arriving pre-tombstoned is rejected', () =>
    addDoc(commentsA, newComment({ deletedAt: serverTimestamp() }))
  );
  await expectDenied('commenting on a dog that does not exist rejected', () =>
    addDoc(collection(alice, 'dogs', 'ghost-dog', 'comments'), newComment())
  );
  await expectAllowed('signed-in user can read comments', () =>
    getDocs(commentsB)
  );
  await expectDenied('signed-out user cannot read comments (not public)', () =>
    getDocs(collection(anon, 'dogs', 'dog-alice', 'comments'))
  );
  await expectAllowed(
    'collection-group query on own comments works (account deletion needs it)',
    () =>
      getDocs(
        query(collectionGroup(alice, 'comments'), where('authorId', '==', 'alice'))
      )
  );
  await expectDenied('signed-out collection-group query on comments denied', () =>
    getDocs(query(collectionGroup(anon, 'comments'), where('authorId', '==', 'alice')))
  );

  if (good) {
    const cA = doc(alice, 'dogs', 'dog-alice', 'comments', good.id);
    const cB = doc(bob, 'dogs', 'dog-alice', 'comments', good.id);
    await expectDenied("stranger cannot edit someone else's comment", () =>
      updateDoc(cB, { body: 'rewritten by bob' })
    );
    await expectDenied("stranger cannot tombstone someone else's comment", () =>
      updateDoc(cB, { body: '', deletedAt: serverTimestamp() })
    );
    await expectDenied("stranger cannot delete someone else's comment", () =>
      deleteDoc(cB)
    );
    await expectDenied('author cannot edit their own comment (report trail)', () =>
      updateDoc(cA, { body: 'edited by author' })
    );
    await expectDenied('author cannot hard-delete (tombstone only)', () =>
      deleteDoc(cA)
    );
    await expectDenied('a tombstone cannot also change the name', () =>
      updateDoc(cA, { body: '', deletedAt: serverTimestamp(), authorName: 'Zed' })
    );
    await expectDenied('a tombstone cannot be backdated', () =>
      updateDoc(cA, { body: '', deletedAt: new Date(2020, 0, 1) })
    );
    await expectAllowed('author CAN tombstone their own comment', () =>
      updateDoc(cA, { body: '', deletedAt: serverTimestamp() })
    );
    await expectDenied('a tombstone cannot be re-deleted or altered', () =>
      updateDoc(cA, { body: '', deletedAt: serverTimestamp() })
    );
  }

  // --- Account deletion: comments lose text AND name (F-014 via F-016) ---
  console.log('\n— Comments: account deletion —');
  const live = await expectAllowed('a live comment to de-attribute', () =>
    addDoc(commentsA, newComment({ body: 'He likes the biscuit man' }))
  );
  if (live) {
    const lA = doc(alice, 'dogs', 'dog-alice', 'comments', live.id);
    const lB = doc(bob, 'dogs', 'dog-alice', 'comments', live.id);
    const wipe = { body: '', authorId: '', authorName: 'a neighbor' };
    await expectDenied("stranger cannot de-attribute someone else's comment", () =>
      updateDoc(lB, { ...wipe, deletedAt: serverTimestamp() })
    );
    await expectDenied('de-attribution must also clear the text', () =>
      updateDoc(lA, { authorId: '', authorName: 'a neighbor', deletedAt: serverTimestamp() })
    );
    await expectDenied('de-attribution must stamp deletedAt on a live comment', () =>
      updateDoc(lA, wipe)
    );
    await expectDenied('de-attribution cannot set an arbitrary author name', () =>
      updateDoc(lA, { ...wipe, authorName: 'Someone Else', deletedAt: serverTimestamp() })
    );
    await expectAllowed('author CAN blank and de-attribute a live comment', () =>
      updateDoc(lA, { ...wipe, deletedAt: serverTimestamp() })
    );
    // One-way: with authorId blanked nothing can fire on it again.
    await expectDenied('a de-attributed comment cannot be touched again', () =>
      updateDoc(lA, { body: '', deletedAt: serverTimestamp() })
    );
  }

  const gone = await expectAllowed('an already-deleted comment to de-attribute', async () => {
    const ref = await addDoc(commentsA, newComment({ body: 'oops' }));
    await updateDoc(ref, { body: '', deletedAt: serverTimestamp() });
    return ref;
  });
  if (gone) {
    const gA = doc(alice, 'dogs', 'dog-alice', 'comments', gone.id);
    await expectDenied("de-attribution cannot restamp a tombstone's deletedAt", () =>
      updateDoc(gA, {
        body: '',
        authorId: '',
        authorName: 'a neighbor',
        deletedAt: serverTimestamp(),
      })
    );
    await expectAllowed('author CAN strip their name from a tombstoned comment', () =>
      updateDoc(gA, { body: '', authorId: '', authorName: 'a neighbor' })
    );
  }

  console.log('\n— Reports —');
  const reportsB = collection(bob, 'reports');
  // Reports carry their own deletion date for the TTL policy (report.dart).
  const daysFromNow = (d) => new Date(Date.now() + d * 86400000);
  const commentReport = (over = {}) => ({
    targetType: 'comment',
    dogId: 'dog-alice',
    commentId: 'c-1',
    authorId: 'alice',
    bodySnapshot: 'snapshot',
    reason: 'harassment',
    reporterId: 'bob',
    createdAt: serverTimestamp(),
    expireAt: daysFromNow(358),
    ...over,
  });
  const dogReport = (over = {}) => ({
    targetType: 'dog',
    dogId: 'dog-alice',
    authorId: 'alice',
    bodySnapshot: 'Bruno. Lives by the tea stall',
    reason: 'other',
    reporterId: 'bob',
    createdAt: serverTimestamp(),
    expireAt: daysFromNow(358),
    ...over,
  });
  const report = await expectAllowed('user can report a comment', () =>
    addDoc(reportsB, commentReport())
  );
  await expectAllowed('user can report a dog profile', () =>
    addDoc(reportsB, dogReport())
  );
  await expectAllowed('report without authorId accepted (author has left)', () => {
    const r = commentReport();
    delete r.authorId;
    return addDoc(reportsB, r);
  });
  await expectDenied('report with a forged reporterId rejected', () =>
    addDoc(reportsB, commentReport({ reporterId: 'alice' }))
  );
  await expectDenied('signed-out user cannot report', () =>
    addDoc(collection(anon, 'reports'), commentReport({ reporterId: 'anon' }))
  );
  await expectDenied('report with an invalid reason rejected', () =>
    addDoc(reportsB, commentReport({ reason: 'because-i-said-so' }))
  );
  await expectDenied('report with an unknown target type rejected', () =>
    addDoc(reportsB, commentReport({ targetType: 'user' }))
  );
  await expectDenied('comment report without a commentId rejected', () => {
    const r = commentReport();
    delete r.commentId;
    return addDoc(reportsB, r);
  });
  await expectDenied('dog report carrying a commentId rejected', () =>
    addDoc(reportsB, dogReport({ commentId: 'c-1' }))
  );
  await expectDenied('report about a dog that does not exist rejected', () =>
    addDoc(reportsB, dogReport({ dogId: 'ghost-dog' }))
  );
  await expectDenied('report with an extra field rejected', () =>
    addDoc(reportsB, commentReport({ note: 'anything' }))
  );
  await expectDenied('report with a null authorId rejected (omit it instead)', () =>
    addDoc(reportsB, commentReport({ authorId: null }))
  );
  await expectDenied('oversized evidence snapshot rejected', () =>
    addDoc(reportsB, commentReport({ bodySnapshot: 'x'.repeat(1001) }))
  );
  await expectDenied('old chat-shaped report rejected', () =>
    addDoc(reportsB, {
      reporterId: 'bob',
      roomId: 'everyone',
      messageId: 'msg-1',
      bodySnapshot: 'snapshot',
      reason: 'spam',
      createdAt: serverTimestamp(),
    })
  );
  await expectDenied('report without an expireAt rejected (would be kept forever)', () => {
    const r = commentReport();
    delete r.expireAt;
    return addDoc(reportsB, r);
  });
  await expectDenied('report kept longer than a year rejected', () =>
    addDoc(reportsB, commentReport({ expireAt: daysFromNow(366) }))
  );
  await expectDenied('report set to expire too soon rejected', () =>
    addDoc(reportsB, dogReport({ expireAt: daysFromNow(300) }))
  );
  await expectDenied('report with a non-timestamp expireAt rejected', () =>
    addDoc(reportsB, commentReport({ expireAt: 'next year' }))
  );
  await expectDenied('NOBODY can list reports (not even the reporter)', () =>
    getDocs(reportsB)
  );
  if (report) {
    const reportRef = doc(bob, 'reports', report.id);
    await expectDenied('reporter cannot re-read their own report', () =>
      getDoc(reportRef)
    );
    await expectDenied('reporter cannot amend a filed report', () =>
      updateDoc(reportRef, { reason: 'spam' })
    );
    await expectDenied('reporter cannot retract a filed report', () =>
      deleteDoc(reportRef)
    );
  }

  console.log('\n— Map pins (ADR-0023) —');
  const DAY = 86400e3;
  const in28d = () => Timestamp.fromMillis(Date.now() + 28 * DAY);
  const mapDog = (name, kind, extra = {}) => ({
    name,
    kind,
    status: 'active',
    sex: 'unknown',
    ageBand: 'adult',
    earNotch: 'unsure',
    registeredBy: 'alice',
    createdAt: serverTimestamp(),
    ...extra,
  });
  const seededPin = (name, kind) => ({
    cell: kind === 'street' ? 'tdr1v9q' : 'tdr1v9',
    kind,
    name,
    seenAt: Timestamp.now(),
    ...(kind === 'street' ? { expireAt: in28d() } : {}),
  });
  // Each case that changes state gets its own dog, like dog-leaving above.
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, 'dogs', 'dog-street'), mapDog('Moti', 'street'));
    await setDoc(doc(db, 'dogs', 'dog-pet'), mapDog('Coco', 'pet'));
    await setDoc(
      doc(db, 'dogs', 'dog-archived'),
      mapDog('Gone', 'street', { status: 'archived' })
    );
    // Archived by their owner: recently, long ago (round 2 would have purged
    // it at 30 days; ADR-0030 keeps archived dogs until restored or deleted),
    // and dog-archived above has no stamp at all (archived before the stamp
    // existed).
    await setDoc(
      doc(db, 'dogs', 'dog-removed-recent'),
      mapDog('Recent', 'street', {
        status: 'archived',
        archivedAt: Timestamp.fromMillis(Date.now() - 2 * DAY),
      })
    );
    await setDoc(
      doc(db, 'dogs', 'dog-removed-old'),
      mapDog('Old', 'street', {
        status: 'archived',
        archivedAt: Timestamp.fromMillis(Date.now() - 31 * DAY),
      })
    );
    await setDoc(doc(db, 'dogs', 'dog-kind'), mapDog('Pixel', 'street'));
    await setDoc(doc(db, 'mapPins', 'dog-kind'), seededPin('Pixel', 'street'));
    await setDoc(doc(db, 'dogs', 'dog-archive-map'), mapDog('Tiger', 'street'));
    await setDoc(
      doc(db, 'mapPins', 'dog-archive-map'),
      seededPin('Tiger', 'street')
    );
    await setDoc(doc(db, 'dogs', 'dog-leaving-nopin'), mapDog('Bholu', 'street'));
    await setDoc(doc(db, 'dogs', 'dog-leaving-map'), mapDog('Sheru', 'pet'));
    await setDoc(
      doc(db, 'mapPins', 'dog-leaving-map'),
      seededPin('Sheru', 'pet')
    );
  });

  // Pins written now are geohash-8 for both kinds (ADR-0033).
  const streetPin = (over = {}) => ({
    cell: 'tdr1v9qp',
    kind: 'street',
    name: 'Moti',
    seenAt: serverTimestamp(),
    ...over,
  });
  const petPin = (over = {}) => ({
    cell: 'tdr1v9pb',
    kind: 'pet',
    name: 'Coco',
    seenAt: serverTimestamp(),
    ...over,
  });
  const pinA = (id) => doc(alice, 'mapPins', id);

  // Who may place a pin.
  await expectDenied('signed-out user cannot place a pin', () =>
    setDoc(doc(anon, 'mapPins', 'dog-street'), streetPin())
  );
  await expectDenied("nobody can place a pin for someone else's dog", () =>
    setDoc(doc(bob, 'mapPins', 'dog-street'), streetPin())
  );
  await expectDenied('no pin for a dog that does not exist', () =>
    setDoc(pinA('no-such-dog'), streetPin())
  );
  await expectDenied('no pin for a dog without a kind (registered before the map)', () =>
    setDoc(pinA('dog-alice'), streetPin({ name: 'Bruno' }))
  );
  await expectDenied('no pin for an archived dog', () =>
    setDoc(pinA('dog-archived'), streetPin({ name: 'Gone' }))
  );

  // The cell length is the privacy promise: geohash-8 for both kinds, or the
  // length older builds wrote (7 street, 6 pet), never finer.
  await expectDenied('street pin finer than geohash-8 rejected', () =>
    setDoc(pinA('dog-street'), streetPin({ cell: 'tdr1v9qpx' }))
  );
  await expectDenied('pet pin finer than geohash-8 rejected', () =>
    setDoc(pinA('dog-pet'), petPin({ cell: 'tdr1v9pbx' }))
  );
  await expectDenied('street pin at geohash-6 rejected (legacy length is per kind)', () =>
    setDoc(pinA('dog-street'), streetPin({ cell: 'tdr1v9' }))
  );
  await expectDenied('pet pin at geohash-7 rejected (legacy length is per kind)', () =>
    setDoc(pinA('dog-pet'), petPin({ cell: 'tdr1v9q' }))
  );
  await expectDenied('pin at geohash-5 rejected', () =>
    setDoc(pinA('dog-street'), streetPin({ cell: 'tdr1v' }))
  );
  await expectDenied('cell that is not a geohash rejected', () =>
    setDoc(pinA('dog-street'), streetPin({ cell: 'tdr1va9q' }))
  );

  // Shape and copies.
  await expectDenied('pin kind must match the dog', () =>
    setDoc(pinA('dog-street'), streetPin({ kind: 'pet', cell: 'tdr1v9' }))
  );
  await expectDenied('pin name must match the dog', () =>
    setDoc(pinA('dog-street'), streetPin({ name: 'Someone Else' }))
  );
  await expectDenied('no exact coordinates (or any other field) on a pin', () =>
    setDoc(pinA('dog-street'), streetPin({ lat: 12.9352, lng: 77.6245 }))
  );
  await expectDenied('oversized thumbnail rejected', () =>
    setDoc(pinA('dog-street'), streetPin({ thumb: 'x'.repeat(12001) }))
  );
  await expectDenied('a back-dated sighting rejected', () =>
    setDoc(
      pinA('dog-street'),
      streetPin({
        seenAt: Timestamp.fromMillis(Date.now() - 10 * DAY),
        expireAt: Timestamp.fromMillis(Date.now() + 18 * DAY),
      })
    )
  );
  await expectAllowed('street pin with no expiry allowed (placed from where the dog lives)', () =>
    setDoc(pinA('dog-street'), streetPin())
  );
  await expectAllowed("street pin with an older build's 28-day expiry still allowed", () =>
    setDoc(pinA('dog-street'), streetPin({ expireAt: in28d() }))
  );
  await expectDenied('street pin with a non-timestamp expiry rejected', () =>
    setDoc(pinA('dog-street'), streetPin({ expireAt: 'never' }))
  );
  await expectDenied('street pin that lasts 60 days rejected', () =>
    setDoc(
      pinA('dog-street'),
      streetPin({ expireAt: Timestamp.fromMillis(Date.now() + 60 * DAY) })
    )
  );
  await expectDenied('pet pin with an expiry rejected (pets do not expire)', () =>
    setDoc(pinA('dog-pet'), petPin({ expireAt: in28d() }))
  );
  await expectAllowed("an older build's street pin at geohash-7 still allowed", () =>
    setDoc(pinA('dog-street'), streetPin({ cell: 'tdr1v9q' }))
  );
  await expectAllowed("an older build's pet pin at geohash-6 still allowed", () =>
    setDoc(pinA('dog-pet'), petPin({ cell: 'tdr1v9' }))
  );
  await expectAllowed('registrant places a street pin at geohash-8', () =>
    setDoc(pinA('dog-street'), streetPin({ thumb: 'aGVsbG8=' }))
  );
  await expectAllowed('owner shows their pet at geohash-8', () =>
    setDoc(pinA('dog-pet'), petPin())
  );

  // Reading.
  await expectDenied('signed-out user cannot read a pin', () =>
    getDoc(doc(anon, 'mapPins', 'dog-street'))
  );
  await expectAllowed('signed-in user can read a pin', () =>
    getDoc(doc(bob, 'mapPins', 'dog-street'))
  );
  const area = (db, ...extra) =>
    query(
      collection(db, 'mapPins'),
      where('cell', '>=', 'tdr1'),
      where('cell', '<', 'tdr1~'),
      ...extra
    );
  await expectAllowed('the map can query the visible area (≤ 200 pins)', () =>
    getDocs(area(bob, limit(200)))
  );
  await expectDenied('an unbounded pin query is refused', () =>
    getDocs(area(bob))
  );
  await expectDenied('a pin query over 200 is refused', () =>
    getDocs(area(bob, limit(201)))
  );

  // Moving and editing.
  await expectDenied('moving a pin without a new sighting time rejected', () =>
    updateDoc(pinA('dog-street'), { cell: 'tdr1v9r' })
  );
  await expectAllowed('the owner moves the pin to where the dog lives, stamped now', () =>
    updateDoc(pinA('dog-street'), {
      cell: 'tdr1v9rb',
      seenAt: serverTimestamp(),
    })
  );
  await expectDenied("nobody can move someone else's pin", () =>
    updateDoc(doc(bob, 'mapPins', 'dog-street'), {
      cell: 'tdr1v9s',
      seenAt: serverTimestamp(),
      expireAt: in28d(),
    })
  );
  await expectDenied('renaming a dog while its pin keeps the old name rejected', () =>
    updateDoc(doc(alice, 'dogs', 'dog-street'), {
      name: 'Moti Junior',
      updatedAt: serverTimestamp(),
    })
  );
  await expectAllowed('renaming a dog and its pin together is allowed', () => {
    const b = writeBatch(alice);
    b.update(doc(alice, 'dogs', 'dog-street'), {
      name: 'Moti Junior',
      updatedAt: serverTimestamp(),
    });
    b.update(pinA('dog-street'), { name: 'Moti Junior' });
    return b.commit();
  });

  // The pin goes when the dog stops being shown.
  await expectDenied('a dog cannot change kind while its old pin stays', () =>
    updateDoc(doc(alice, 'dogs', 'dog-kind'), {
      kind: 'pet',
      updatedAt: serverTimestamp(),
    })
  );
  await expectAllowed('changing kind and removing the pin together is allowed', () => {
    const b = writeBatch(alice);
    b.update(doc(alice, 'dogs', 'dog-kind'), {
      kind: 'pet',
      updatedAt: serverTimestamp(),
    });
    b.delete(pinA('dog-kind'));
    return b.commit();
  });
  await expectDenied('a dog cannot be archived while its pin stays', () =>
    updateDoc(doc(alice, 'dogs', 'dog-archive-map'), {
      status: 'archived',
      updatedAt: serverTimestamp(),
    })
  );
  await expectAllowed('archiving a dog and removing its pin together is allowed', () => {
    const b = writeBatch(alice);
    b.update(doc(alice, 'dogs', 'dog-archive-map'), {
      status: 'archived',
      archivedAt: serverTimestamp(),
      updatedAt: serverTimestamp(),
    });
    b.delete(pinA('dog-archive-map'));
    return b.commit();
  });
  const restore = (who, id) =>
    updateDoc(doc(who, 'dogs', id), {
      status: 'active',
      archivedAt: deleteField(),
      updatedAt: serverTimestamp(),
    });
  await expectDenied("a stranger cannot restore someone else's removed dog", () =>
    restore(bob, 'dog-removed-recent')
  );
  await expectAllowed('the owner restores a recently archived dog', () =>
    restore(alice, 'dog-removed-recent')
  );
  await expectAllowed('the owner restores a dog archived long ago (no 30-day limit, ADR-0030)', () =>
    restore(alice, 'dog-removed-old')
  );
  await expectAllowed('a dog archived before the clock existed can be restored', () =>
    restore(alice, 'dog-archived')
  );
  await expectDenied("nobody can take down someone else's pin", () =>
    deleteDoc(doc(bob, 'mapPins', 'dog-pet'))
  );
  await expectAllowed('owner turns "Show on map" off: the pin goes at once', () =>
    deleteDoc(pinA('dog-pet'))
  );
  await expectDenied('account deletion cannot de-attribute a dog that still has a pin', () =>
    updateDoc(doc(alice, 'dogs', 'dog-leaving-map'), { registeredBy: '' })
  );
  await expectAllowed('account deletion removes the pin and de-attributes in one batch', () => {
    const b = writeBatch(alice);
    b.delete(pinA('dog-leaving-map'));
    b.update(doc(alice, 'dogs', 'dog-leaving-map'), { registeredBy: '' });
    return b.commit();
  });

  await expectAllowed('account deletion batch works for a dog that has no pin', () => {
    const b = writeBatch(alice);
    b.delete(pinA('dog-leaving-nopin'));
    b.update(doc(alice, 'dogs', 'dog-leaving-nopin'), { registeredBy: '' });
    return b.commit();
  });

  // Registration writes the dog, its photo and its pin together.
  await expectDenied('a dog kind outside street|pet rejected', () =>
    addDoc(collection(bob, 'dogs'), { ...validDog('bob'), kind: 'stray' })
  );
  await expectAllowed('register batch: new street dog + photo + pin', () => {
    const b = writeBatch(alice);
    const dogRef = doc(collection(alice, 'dogs'));
    b.set(dogRef, { ...validDog('alice'), kind: 'street' });
    b.set(doc(alice, 'dogs', dogRef.id, 'photos', 'map-p1'), validPhoto('alice'));
    b.set(doc(alice, 'mapPins', dogRef.id), streetPin({ name: 'Laddu' }));
    return b.commit();
  });
  await expectDenied('register batch with a pin for a dog of the other kind rejected', () => {
    const b = writeBatch(alice);
    const dogRef = doc(collection(alice, 'dogs'));
    b.set(dogRef, { ...validDog('alice'), kind: 'pet' });
    b.set(doc(alice, 'mapPins', dogRef.id), streetPin({ name: 'Laddu' }));
    return b.commit();
  });

  console.log('\n— Early upload: draft photos (ADR-0045) —');
  const draftPhoto = (uploadedBy) => ({
    ...validPhoto(uploadedBy),
    draft: true,
  });
  const draft = (db, dogId, id) => doc(db, 'dogs', dogId, 'photos', id);
  await expectAllowed('a draft photo under a dog id not yet registered', () =>
    setDoc(draft(alice, 'draft-dog', 'd1'), draftPhoto('alice'))
  );
  await expectAllowed('the same draft sent again (a retry) overwrites it', () =>
    setDoc(draft(alice, 'draft-dog', 'd1'), draftPhoto('alice'))
  );
  await expectDenied('nobody reads a draft: not a stranger', () =>
    getDoc(draft(bob, 'draft-dog', 'd1'))
  );
  await expectDenied('nobody reads a draft: not signed out', () =>
    getDoc(draft(anon, 'draft-dog', 'd1'))
  );
  await expectDenied('nobody lists drafts', () =>
    getDocs(collection(bob, 'dogs', 'draft-dog', 'photos'))
  );
  await expectDenied("a stranger can't overwrite someone's draft", () =>
    setDoc(draft(bob, 'draft-dog', 'd1'), draftPhoto('bob'))
  );
  await expectDenied("a stranger can't delete someone's draft", () =>
    deleteDoc(draft(bob, 'draft-dog', 'd1'))
  );
  await expectDenied('a draft into a dog that exists (someone else\'s) rejected', () =>
    setDoc(draft(bob, 'dog-alice', 'd2'), draftPhoto('bob'))
  );
  await expectDenied('a draft into your own registered dog rejected too', () =>
    setDoc(draft(alice, 'dog-alice', 'd2'), draftPhoto('alice'))
  );
  await expectDenied('a draft in someone else\'s name rejected', () =>
    setDoc(draft(bob, 'draft-dog-2', 'd1'), draftPhoto('alice'))
  );
  await expectDenied('a draft over 900,000 characters rejected', () =>
    setDoc(draft(alice, 'draft-dog-2', 'd1'), {
      ...draftPhoto('alice'),
      inlineData: 'a'.repeat(900001),
    })
  );
  await expectDenied('a draft that is not a body photo rejected', () =>
    setDoc(draft(alice, 'draft-dog-2', 'd1'), { ...draftPhoto('alice'), type: 'nose' })
  );
  await expectDenied('a draft with a Storage path rejected', () =>
    setDoc(draft(alice, 'draft-dog-2', 'd1'), {
      ...draftPhoto('alice'),
      storagePath: 'dogs/draft-dog-2/photos/d1.jpg',
    })
  );
  await expectDenied('a draft with an embedding rejected (AI-only)', () =>
    setDoc(draft(alice, 'draft-dog-2', 'd1'), {
      ...draftPhoto('alice'),
      embedding: [0.1],
    })
  );
  await expectDenied('a draft with a frame rejected (set at register)', () =>
    setDoc(draft(alice, 'draft-dog-2', 'd1'), {
      ...draftPhoto('alice'),
      crop: { x: 0, y: 0, w: 1, h: 1 },
    })
  );
  await expectDenied('draft: false is not a draft (and not a photo)', () =>
    setDoc(draft(alice, 'draft-dog-2', 'd1'), { ...draftPhoto('alice'), draft: false })
  );
  await expectAllowed('the sender deletes a removed photo\'s draft', () =>
    deleteDoc(draft(alice, 'draft-dog', 'd1'))
  );

  // Register with every photo sent early: the dog, its pin and the drafts
  // made its photos, in one batch, at the wizard's limit of five photos.
  for (const id of ['e1', 'e2', 'e3', 'e4', 'e5']) {
    await setDoc(draft(alice, 'early-dog', id), draftPhoto('alice'));
  }
  await setDoc(draft(bob, 'early-dog', 'bobs'), draftPhoto('bob'));
  await expectDenied("register can't take someone else's draft", () => {
    const b = writeBatch(alice);
    b.set(doc(alice, 'dogs', 'early-dog'), { ...validDog('alice'), kind: 'street' });
    b.update(draft(alice, 'early-dog', 'bobs'), { draft: deleteField() });
    return b.commit();
  });
  await expectDenied('register may not change the photo itself', () => {
    const b = writeBatch(alice);
    b.set(doc(alice, 'dogs', 'early-dog'), { ...validDog('alice'), kind: 'street' });
    b.update(draft(alice, 'early-dog', 'e1'), {
      draft: deleteField(),
      inlineData: 'b3RoZXI=',
    });
    return b.commit();
  });
  await expectDenied('register must take the draft mark off', () => {
    const b = writeBatch(alice);
    b.set(doc(alice, 'dogs', 'early-dog'), { ...validDog('alice'), kind: 'street' });
    b.update(draft(alice, 'early-dog', 'e1'), { crop: { x: 0, y: 0, w: 1, h: 1 } });
    return b.commit();
  });
  await expectDenied('a draft is not made a photo without its dog', () =>
    updateDoc(draft(alice, 'early-dog', 'e1'), { draft: deleteField() })
  );
  await expectAllowed('register batch: dog + pin + five drafts made its photos', () => {
    const b = writeBatch(alice);
    b.set(doc(alice, 'dogs', 'early-dog'), {
      ...validDog('alice'),
      kind: 'street',
      primaryPhotoId: 'e1',
    });
    b.set(doc(alice, 'mapPins', 'early-dog'), streetPin({ name: 'Laddu' }));
    b.update(draft(alice, 'early-dog', 'e1'), {
      draft: deleteField(),
      crop: { x: 0.1, y: 0.1, w: 0.8, h: 0.8 },
    });
    for (const id of ['e2', 'e3', 'e4', 'e5']) {
      b.update(draft(alice, 'early-dog', id), { draft: deleteField() });
    }
    return b.commit();
  });
  await expectAllowed('a registered dog\'s early photo is public like any', () =>
    getDoc(draft(anon, 'early-dog', 'e2'))
  );
  await expectDenied('a draft is never made again once registered', () =>
    setDoc(draft(alice, 'early-dog', 'e6'), draftPhoto('alice'))
  );
  await expectDenied('a published photo is not a draft: the draft delete refuses bob', () =>
    deleteDoc(draft(bob, 'early-dog', 'e2'))
  );
  // A removed photo whose delete never landed (bad Wi-Fi): Register deletes
  // it in the dog's batch, and a stray whose delete did land is no failure.
  await setDoc(draft(alice, 'stray-dog', 'keep'), draftPhoto('alice'));
  await setDoc(draft(alice, 'stray-dog', 'removed'), draftPhoto('alice'));
  await expectDenied("a stranger can't delete a photo that isn't there under someone's dog", () =>
    deleteDoc(draft(bob, 'dog-alice', 'nothing'))
  );
  await expectDenied('nothing to delete under a dog nobody registered', () =>
    deleteDoc(draft(alice, 'no-such-dog', 'nothing'))
  );
  await expectDenied("register can't delete strays under someone else's id", () => {
    const b = writeBatch(bob);
    b.set(doc(bob, 'dogs', 'stray-dog'), validDog('bob'));
    b.delete(draft(bob, 'stray-dog', 'removed'));
    return b.commit();
  });
  await expectAllowed('register batch deletes a stray draft and one already gone', () => {
    const b = writeBatch(alice);
    b.set(doc(alice, 'dogs', 'stray-dog'), { ...validDog('alice'), primaryPhotoId: 'keep' });
    b.update(draft(alice, 'stray-dog', 'keep'), { draft: deleteField() });
    b.delete(draft(alice, 'stray-dog', 'removed'));
    b.delete(draft(alice, 'stray-dog', 'never-landed'));
    return b.commit();
  });
  await expectAllowed('the stray is gone once the dog is public', () =>
    getDoc(draft(anon, 'stray-dog', 'removed')).then((s) => {
      if (s.exists()) throw new Error('the stray is still there');
    })
  );

  await expectAllowed('register batch mixing a draft and a photo written then', () => {
    const b = writeBatch(alice);
    return setDoc(draft(alice, 'early-dog-2', 'm2'), draftPhoto('alice')).then(() => {
      b.set(doc(alice, 'dogs', 'early-dog-2'), validDog('alice'));
      b.set(draft(alice, 'early-dog-2', 'm1'), validPhoto('alice'));
      b.update(draft(alice, 'early-dog-2', 'm2'), { draft: deleteField() });
      return b.commit();
    });
  });

  console.log('\n— Archive and delete: who sees what (ADR-0030) —');
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(
      doc(db, 'dogs', 'dog-hidden'),
      mapDog('Kalu', 'street', {
        status: 'archived',
        archivedAt: Timestamp.fromMillis(Date.now() - DAY),
      })
    );
    await setDoc(doc(db, 'dogs', 'dog-hidden', 'photos', 'p1'), { type: 'body' });
    await setDoc(doc(db, 'dogs', 'dog-hidden', 'comments', 'c1'), {
      authorId: 'bob',
      text: 'Seen near the gate',
      createdAt: Timestamp.now(),
    });
    // What "Delete for good" leaves while an open report holds it back: a
    // tombstone the Admin SDK wrote, naming nobody.
    await setDoc(doc(db, 'dogs', 'dog-tombstone'), {
      status: 'deleted',
      deletedBy: 'alice',
      deletedAt: Timestamp.now(),
      purgeHeldAt: Timestamp.now(),
    });
    await setDoc(doc(db, 'dogs', 'dog-tombstone', 'comments', 'c1'), {
      authorId: 'bob',
      text: 'Reported comment',
      createdAt: Timestamp.now(),
    });
  });
  await expectAllowed('the owner reads their archived dog (their Archive list)', () =>
    getDoc(doc(alice, 'dogs', 'dog-hidden'))
  );
  await expectDenied("a stranger cannot read someone else's archived dog", () =>
    getDoc(doc(bob, 'dogs', 'dog-hidden'))
  );
  await expectDenied('signed out cannot read an archived dog', () =>
    getDoc(doc(anon, 'dogs', 'dog-hidden'))
  );
  await expectAllowed('the owner sees their archived dog\'s photos', () =>
    getDoc(doc(alice, 'dogs', 'dog-hidden', 'photos', 'p1'))
  );
  await expectDenied("a stranger cannot read an archived dog's photos", () =>
    getDoc(doc(bob, 'dogs', 'dog-hidden', 'photos', 'p1'))
  );
  await expectDenied("signed out cannot list an archived dog's photos", () =>
    getDocs(collection(anon, 'dogs', 'dog-hidden', 'photos'))
  );
  await expectAllowed("the owner reads their archived dog's comments", () =>
    getDocs(collection(alice, 'dogs', 'dog-hidden', 'comments'))
  );
  await expectDenied("a stranger cannot read an archived dog's comments", () =>
    getDocs(collection(bob, 'dogs', 'dog-hidden', 'comments'))
  );
  await expectDenied('nobody reads a deleted dog, not even its former owner', () =>
    getDoc(doc(alice, 'dogs', 'dog-tombstone'))
  );
  await expectDenied("nobody reads a deleted dog's held comments through the dog", () =>
    getDocs(collection(alice, 'dogs', 'dog-tombstone', 'comments'))
  );
  await expectAllowed('a missing dog reads as not found, not denied', () =>
    getDoc(doc(bob, 'dogs', 'no-such-dog'))
  );
  await expectAllowed('the public dog list (status == active) still works', () =>
    getDocs(query(collection(anon, 'dogs'), where('status', '==', 'active')))
  );
  await expectDenied('an unfiltered dog list is refused (it could hold hidden dogs)', () =>
    getDocs(collection(bob, 'dogs'))
  );
  await expectAllowed("the owner's Archive query (registeredBy + archived) works", () =>
    getDocs(
      query(
        collection(alice, 'dogs'),
        where('registeredBy', '==', 'alice'),
        where('status', '==', 'archived')
      )
    )
  );
  await expectAllowed("the owner's query on registeredBy alone works (account deletion)", () =>
    getDocs(query(collection(alice, 'dogs'), where('registeredBy', '==', 'alice')))
  );
  await expectDenied("a stranger cannot query someone else's Archive", () =>
    getDocs(
      query(
        collection(bob, 'dogs'),
        where('registeredBy', '==', 'alice'),
        where('status', '==', 'archived')
      )
    )
  );
  await expectAllowed('a comment author still finds their own comments (account deletion)', () =>
    getDocs(query(collectionGroup(bob, 'comments'), where('authorId', '==', 'bob')))
  );
  await expectDenied("a collection-group query cannot read other people's comments", () =>
    getDocs(query(collectionGroup(alice, 'comments'), where('authorId', '==', 'bob')))
  );
  await expectDenied('the app cannot mark a dog deleted (only the AI service can)', () =>
    updateDoc(doc(alice, 'dogs', 'dog-hidden'), {
      status: 'deleted',
      updatedAt: serverTimestamp(),
    })
  );

  // Where the dog lives (round 3): city words and how the place was set.
  console.log('\n— Where the dog lives —');
  await expectAllowed('register with a city and homeSource area', () =>
    addDoc(collection(bob, 'dogs'), {
      ...validDog('bob'),
      city: 'Bengaluru',
      homeSource: 'area',
      approxLocation: { geohash: 'tdr1w' },
    })
  );
  await expectDenied('a homeSource outside area|pin|here|checked rejected', () =>
    addDoc(collection(bob, 'dogs'), { ...validDog('bob'), homeSource: 'gps' })
  );
  await expectDenied('a city over 60 chars rejected', () =>
    addDoc(collection(bob, 'dogs'), { ...validDog('bob'), city: 'x'.repeat(61) })
  );
  await expectAllowed('owner fix-up: new area cell and homeSource', () =>
    updateDoc(doc(alice, 'dogs', 'dog-alice'), {
      approxLocation: { geohash: 'tdr1w' },
      homeSource: 'area',
      city: 'Bengaluru',
      updatedAt: serverTimestamp(),
    })
  );
  await expectAllowed('owner says the old place is right (checked)', () =>
    updateDoc(doc(alice, 'dogs', 'dog-alice'), {
      homeSource: 'checked',
      updatedAt: serverTimestamp(),
    })
  );
  await expectDenied('someone else cannot fix another owner’s dog’s place', () =>
    updateDoc(doc(bob, 'dogs', 'dog-alice'), {
      approxLocation: { geohash: 'tdr1w' },
      homeSource: 'area',
      updatedAt: serverTimestamp(),
    })
  );
  await expectDenied('the public dog doc still refuses a cell finer than 5', () =>
    updateDoc(doc(alice, 'dogs', 'dog-alice'), {
      approxLocation: { geohash: 'tdr1wxy' },
      homeSource: 'pin',
      updatedAt: serverTimestamp(),
    })
  );

  // Place trust (round 8, ADR-0047): source + its fixed confidence, and a
  // conflict's other side as a coarse cell only.
  console.log('\n— Place trust —');
  await expectAllowed('register with placeSource here (high) and evidence', () =>
    addDoc(collection(bob, 'dogs'), {
      ...validDog('bob'),
      homeSource: 'here',
      approxLocation: { geohash: 'ttnfv' },
      placeSource: 'here',
      placeConfidence: 'high',
      placeEvidence: { source: 'photo', geohash: 'tunkx' },
    })
  );
  await expectAllowed('register with an open conflict (low)', () =>
    addDoc(collection(bob, 'dogs'), {
      ...validDog('bob'),
      approxLocation: { geohash: 'ttnfv' },
      placeSource: 'conflict',
      placeConfidence: 'low',
      placeEvidence: { source: 'photo', geohash: 'tunkx' },
    })
  );
  for (const [source, confidence] of [
    ['typed', 'high'], ['upload', 'medium'], ['here', 'low'], ['conflict', 'high'],
  ]) {
    await expectDenied(`placeSource ${source} with confidence ${confidence} rejected`, () =>
      addDoc(collection(bob, 'dogs'), {
        ...validDog('bob'), placeSource: source, placeConfidence: confidence,
      })
    );
  }
  await expectDenied('a placeSource outside the six rejected', () =>
    addDoc(collection(bob, 'dogs'), {
      ...validDog('bob'), placeSource: 'gps', placeConfidence: 'high',
    })
  );
  await expectDenied('placeSource without placeConfidence rejected', () =>
    addDoc(collection(bob, 'dogs'), { ...validDog('bob'), placeSource: 'typed' })
  );
  await expectDenied('placeConfidence without placeSource rejected', () =>
    addDoc(collection(bob, 'dogs'), { ...validDog('bob'), placeConfidence: 'high' })
  );
  await expectDenied('evidence finer than a 5 km cell rejected', () =>
    addDoc(collection(bob, 'dogs'), {
      ...validDog('bob'), placeSource: 'pinned', placeConfidence: 'high',
      placeEvidence: { source: 'photo', geohash: 'tunkxq' },
    })
  );
  await expectDenied('evidence with coordinates rejected', () =>
    addDoc(collection(bob, 'dogs'), {
      ...validDog('bob'), placeSource: 'pinned', placeConfidence: 'high',
      placeEvidence: { source: 'photo', geohash: 'tunkx', lat: 11.9, lon: 92.9 },
    })
  );
  await expectDenied('evidence whose source is a conflict rejected', () =>
    addDoc(collection(bob, 'dogs'), {
      ...validDog('bob'), placeSource: 'pinned', placeConfidence: 'high',
      placeEvidence: { source: 'conflict', geohash: 'tunkx' },
    })
  );
  await expectAllowed('owner answers the conflict: pinned, evidence kept', () =>
    updateDoc(doc(alice, 'dogs', 'dog-alice'), {
      approxLocation: { geohash: 'ttnfv' },
      homeSource: 'pin',
      placeSource: 'pinned',
      placeConfidence: 'high',
      placeEvidence: { source: 'photo', geohash: 'tunkx' },
      updatedAt: serverTimestamp(),
    })
  );
  await expectDenied('owner moves the place: old evidence cannot stay', () =>
    updateDoc(doc(alice, 'dogs', 'dog-alice'), {
      approxLocation: { geohash: 'tdr1w' },
      homeSource: 'pin',
      placeSource: 'pinned',
      placeConfidence: 'high',
      updatedAt: serverTimestamp(),
    })
  );
  await expectAllowed('owner moves the place: evidence removed', () =>
    updateDoc(doc(alice, 'dogs', 'dog-alice'), {
      approxLocation: { geohash: 'tdr1w' },
      homeSource: 'pin',
      placeSource: 'pinned',
      placeConfidence: 'high',
      placeEvidence: deleteField(),
      updatedAt: serverTimestamp(),
    })
  );
  await expectDenied('someone else cannot set another owner’s place trust', () =>
    updateDoc(doc(bob, 'dogs', 'dog-alice'), {
      placeSource: 'pinned',
      placeConfidence: 'high',
      updatedAt: serverTimestamp(),
    })
  );

  // The pack board (ADR-0031): only the AI service writes points.
  console.log('\n— The pack board —');
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, 'scores', 'alice'), {
      points: 15, met: 1, added: 0, weekKey: '2026-W47',
      weekPoints: 15, weekMet: 1, weekAdded: 0, showName: false,
    });
    await setDoc(doc(db, 'scores', 'bob'), {
      points: 40, met: 2, added: 2, weekKey: '2026-W47',
      weekPoints: 40, weekMet: 2, weekAdded: 2, showName: true, name: 'Bob',
    });
    await setDoc(doc(db, 'meets', 'alice_dog-bob'), {
      uid: 'alice', dogId: 'dog-bob', week: '2026-W47', first: true,
    });
    await setDoc(doc(db, 'adds', 'dog-bob'), {
      uid: 'bob', dogId: 'dog-bob', week: '2026-W47', counted: true,
    });
    await setDoc(doc(db, 'pendingMeets', 'alice'), { dogIds: ['dog-bob'] });
  });
  await expectAllowed('a signed-in person reads the week board', () =>
    getDocs(query(collection(alice, 'scores'), where('weekKey', '==', '2026-W47'), limit(50)))
  );
  await expectAllowed('a signed-in person reads someone else’s score', () =>
    getDoc(doc(alice, 'scores', 'bob'))
  );
  await expectDenied('signed out, the board is closed', () =>
    getDoc(doc(anon, 'scores', 'bob'))
  );
  await expectDenied('nobody writes their own score', () =>
    updateDoc(doc(alice, 'scores', 'alice'), { points: 9999 })
  );
  await expectDenied('nobody creates a score', () =>
    setDoc(doc(bob, 'scores', 'carol'), { points: 1 })
  );
  await expectDenied('nobody deletes someone else’s score', () =>
    deleteDoc(doc(alice, 'scores', 'bob'))
  );
  await expectAllowed('a person reads their own meets', () =>
    getDocs(query(collection(alice, 'meets'), where('uid', '==', 'alice')))
  );
  await expectDenied('nobody lists everyone’s meets', () =>
    getDocs(collection(alice, 'meets'))
  );
  await expectDenied('nobody reads someone else’s meet', () =>
    getDoc(doc(bob, 'meets', 'alice_dog-bob'))
  );
  await expectDenied('nobody writes a meet', () =>
    setDoc(doc(alice, 'meets', 'alice_dog-x'), { uid: 'alice', dogId: 'dog-x' })
  );
  await expectDenied('nobody writes an add', () =>
    setDoc(doc(bob, 'adds', 'dog-x'), { uid: 'bob', dogId: 'dog-x', counted: true })
  );
  await expectDenied('nobody reads someone else’s add', () =>
    getDoc(doc(alice, 'adds', 'dog-bob'))
  );
  await expectDenied('pending offers are the service’s alone', () =>
    getDoc(doc(alice, 'pendingMeets', 'alice'))
  );
  await expectDenied('nobody writes an offer', () =>
    setDoc(doc(alice, 'pendingMeets', 'alice'), { dogIds: ['dog-x'] })
  );
  await expectDenied("nobody deletes someone else's offer", () =>
    deleteDoc(doc(alice, 'pendingMeets', 'bob'))
  );
  await expectAllowed('a person deletes their own offer (account deletion)', () =>
    deleteDoc(doc(alice, 'pendingMeets', 'alice'))
  );
  // Account deletion (F-014) clears a person's own board records.
  await expectAllowed('a person deletes their own add', () =>
    deleteDoc(doc(bob, 'adds', 'dog-bob'))
  );
  await expectAllowed('a person deletes their own meet', () =>
    deleteDoc(doc(alice, 'meets', 'alice_dog-bob'))
  );

  // The dog board and pushes (ADR-0044): the service counts and remembers;
  // a person writes only their own push tokens.
  console.log('\n— The dog board and pushes —');
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, 'dogScores', 'dog-alice'), {
      scans: 3, weekKey: '2026-W49', weekScans: 2, name: 'Bruno', kind: 'street' });
    await setDoc(doc(db, 'dogScanDays', 'dog-alice_bob'), {
      dogId: 'dog-alice', uid: 'bob', day: '2026-12-02', week: '2026-W49' });
    await setDoc(doc(db, 'pushLimits', 'nearSeen_tdr1w'), { day: '2026-12-02' });
    await setDoc(doc(db, 'pushTokens', 'bob'), {
      tokens: { 'fA1b:APA91b-x': { platform: 'android' } }, dogScanned: true,
      updatedAt: Timestamp.fromMillis(Date.now()) });
  });
  await expectAllowed('a signed-in person reads the dog board this week', () =>
    getDocs(query(collection(alice, 'dogScores'), where('weekKey', '==', '2026-W49'), limit(50)))
  );
  await expectDenied('signed out, the dog board is closed', () =>
    getDoc(doc(anon, 'dogScores', 'dog-alice'))
  );
  await expectDenied("nobody writes a dog's count, its owner included", () =>
    updateDoc(doc(alice, 'dogScores', 'dog-alice'), { scans: 999 })
  );
  await expectDenied('nobody creates a dog score', () =>
    setDoc(doc(bob, 'dogScores', 'dog-x'), { scans: 1 })
  );
  await expectDenied('scan days are the service’s alone, even your own', () =>
    getDoc(doc(bob, 'dogScanDays', 'dog-alice_bob'))
  );
  await expectDenied('nobody writes a scan day', () =>
    setDoc(doc(bob, 'dogScanDays', 'dog-x_bob'), { dogId: 'dog-x', uid: 'bob' })
  );
  await expectDenied('push limits are closed (read)', () =>
    getDoc(doc(bob, 'pushLimits', 'nearSeen_tdr1w'))
  );
  await expectDenied('push limits are closed (write)', () =>
    deleteDoc(doc(bob, 'pushLimits', 'nearSeen_tdr1w'))
  );
  const tokens = (over = {}) => ({
    tokens: { 'cX9:APA91b-y_z': { platform: 'ios', at: serverTimestamp() } },
    dogScanned: false,
    updatedAt: serverTimestamp(),
    ...over,
  });
  const badTokens = [
    ['an extra field', { uid: 'alice' }],
    ['tokens that are a list', { tokens: ['cX9'] }],
    ['dogScanned that is not a bool', { dogScanned: 'yes' }],
    ['an updatedAt from the past', { updatedAt: Timestamp.fromMillis(Date.now() - 3600 * 1000) }],
    ['more than 10 tokens', { tokens: Object.fromEntries(
      Array.from({ length: 11 }, (_, i) => [`t${i}`, { platform: 'ios' }])) }],
  ];
  for (const [what, over] of badTokens) {
    await expectDenied(`push tokens with ${what} are refused`, () =>
      setDoc(doc(alice, 'pushTokens', 'alice'), tokens(over))
    );
  }
  await expectDenied('push tokens without dogScanned are refused', () => {
    const t = tokens();
    delete t.dogScanned;
    return setDoc(doc(alice, 'pushTokens', 'alice'), t);
  });
  await expectDenied('nobody writes someone else’s push tokens', () =>
    setDoc(doc(alice, 'pushTokens', 'bob'), tokens())
  );
  await expectDenied('nobody reads someone else’s push tokens', () =>
    getDoc(doc(alice, 'pushTokens', 'bob'))
  );
  await expectAllowed('a person saves their own push tokens', () =>
    setDoc(doc(alice, 'pushTokens', 'alice'), tokens())
  );
  await expectAllowed('a person adds a device and turns the switch on', () =>
    setDoc(doc(alice, 'pushTokens', 'alice'), {
      tokens: { 'aB2-c': { platform: 'android', at: serverTimestamp() } },
      dogScanned: true, updatedAt: serverTimestamp() }, { merge: true })
  );
  await expectAllowed('a person reads their own push tokens', () =>
    getDoc(doc(alice, 'pushTokens', 'alice'))
  );
  await expectAllowed('a person deletes their own push tokens (account deletion)', () =>
    deleteDoc(doc(alice, 'pushTokens', 'alice'))
  );
  await expectDenied('nobody deletes someone else’s push tokens', () =>
    deleteDoc(doc(alice, 'pushTokens', 'bob'))
  );
  await expectAllowed('a person deletes their own score', () =>
    deleteDoc(doc(alice, 'scores', 'alice'))
  );

  console.log('\n— Scan confirmations (ADR-0036) —');
  {
    // Receipts are what the AI service wrote for each scan (Admin SDK). A
    // confirmation must match one: same person, a dog the scan returned, the
    // numbers it returned, before expireAt. One receipt per create, because
    // the confirmation's id IS the scanId.
    const HOUR = 3600 * 1000;
    const today = Math.floor(Date.now() / 86400000);
    const top3 = [{ label: 'indie', confidence: 0.8 }];
    const rowAlice = { score: 0.91, rank: 1, breedAgreement: 0.5 };
    const rowAi = { score: 0.7, rank: 2, breedAgreement: null };
    const receipt = (uid, rows, expireInMs = 24 * HOUR) => ({
      uid,
      rows,
      breedTop3: top3,
      pipelineVersion: 'pv-test',
      cropSha256: 'ab'.repeat(32),
      createdAt: Timestamp.fromMillis(Date.now()),
      expireAt: Timestamp.fromMillis(Date.now() + expireInMs),
    });
    const sha256 = (n) => crypto.createHash('sha256').update(Buffer.alloc(n, 7)).digest('hex');
    const crop = (n = 2000) => Bytes.fromUint8Array(new Uint8Array(n).fill(7));
    const scanOf = (scanId, row) => ({
      scanId,
      score: row.score,
      rank: row.rank,
      breedAgreement: row.breedAgreement,
      breedTop3: top3,
      pipelineVersion: 'pv-test',
    });
    const conf = (scanId, confirmerUid, { dogId = 'dog-alice', row = rowAlice,
      answer = 'yes', status, withCrop = answer === 'yes' } = {}) => {
      const d = {
        dogId,
        confirmerUid,
        ownerUid: 'alice',
        answer,
        status,
        scan: scanOf(scanId, row),
        createdAt: serverTimestamp(),
      };
      if (withCrop) d.crop = crop();
      return d;
    };
    // A pending create: the confirmation plus today's quota, in one batch.
    const pendingBatch = (db, uid, scanId, data, count) => {
      const b = writeBatch(db);
      b.set(doc(db, 'scanConfirmations', scanId), data);
      b.set(doc(db, 'confirmQuota', uid), { day: today, count, last: scanId });
      return b.commit();
    };
    const pendingSeed = () => ({
      ...conf('x', 'bob', { status: 'pending' }),
      createdAt: Timestamp.fromMillis(Date.now()),
    });

    await testEnv.withSecurityRulesDisabled(async (ctx) => {
      const db = ctx.firestore();
      const both = { 'dog-alice': rowAlice, 'dog-ai': rowAi };
      await setDoc(doc(db, 'scanReceipts', 'r-a1'), receipt('alice', { 'dog-alice': rowAlice }));
      await setDoc(doc(db, 'scanReceipts', 'r-a2'), receipt('alice', { 'dog-alice': rowAlice }));
      for (const id of ['r-b1', 'r-b2', 'r-b3', 'r-b4']) {
        await setDoc(doc(db, 'scanReceipts', id), receipt('bob', both));
      }
      await setDoc(doc(db, 'scanReceipts', 'r-old'), receipt('bob', both, -HOUR));
      await setDoc(doc(db, 'scanReceipts', 'r-c1'), receipt('carol', both));
      await setDoc(doc(db, 'confirmQuota', 'carol'), { day: today, count: 20, last: 'earlier' });
      for (const id of ['p-1', 'p-2', 'p-3', 'p-4']) {
        await setDoc(doc(db, 'scanConfirmations', id), {
          ...pendingSeed(), scan: scanOf(id, rowAlice),
        });
      }
    });

    const carol = testEnv.authenticatedContext('carol').firestore();
    const admin = testEnv.authenticatedContext('root', { admin: true }).firestore();
    const setReviewer = (reviewer) =>
      testEnv.withSecurityRulesDisabled((ctx) =>
        setDoc(doc(ctx.firestore(), 'config', 'confirmations'), { reviewer })
      );

    // --- create ---
    await expectDenied("the owner's yes cannot be filed as pending", () =>
      setDoc(doc(alice, 'scanConfirmations', 'r-a1'), conf('r-a1', 'alice', { status: 'pending' }))
    );
    await expectDenied("the owner's yes cannot name a dog the scan did not return", () =>
      setDoc(doc(alice, 'scanConfirmations', 'r-a1'),
        conf('r-a1', 'alice', { dogId: 'dog-ai', row: rowAi, status: 'approved' }))
    );
    await expectDenied('a confirmation cannot carry learned', () =>
      setDoc(doc(alice, 'scanConfirmations', 'r-a1'), {
        ...conf('r-a1', 'alice', { status: 'approved' }),
        learned: { modelId: 'm', vector: crop(8) },
      })
    );
    await expectAllowed("the owner's yes counts at once (approved)", () =>
      setDoc(doc(alice, 'scanConfirmations', 'r-a1'), conf('r-a1', 'alice', { status: 'approved' }))
    );
    await expectDenied('a crop over 150000 bytes is refused', () =>
      setDoc(doc(alice, 'scanConfirmations', 'r-a2'), {
        ...conf('r-a2', 'alice', { status: 'approved' }), crop: crop(150001),
      })
    );
    await expectDenied("someone else's receipt cannot be used", () =>
      setDoc(doc(alice, 'scanConfirmations', 'r-b1'), conf('r-b1', 'alice', { status: 'approved' }))
    );
    await expectDenied("someone else's yes cannot be approved by its sender", () =>
      setDoc(doc(bob, 'scanConfirmations', 'r-b1'), conf('r-b1', 'bob', { status: 'approved' }))
    );
    await expectDenied("someone else's yes needs the quota write in the same batch", () =>
      setDoc(doc(bob, 'scanConfirmations', 'r-b1'), conf('r-b1', 'bob', { status: 'pending' }))
    );
    await expectDenied('the quota count must be exactly one more', () =>
      pendingBatch(bob, 'bob', 'r-b1', conf('r-b1', 'bob', { status: 'pending' }), 5)
    );
    await expectDenied('a score that differs from the receipt is refused', () =>
      pendingBatch(bob, 'bob', 'r-b1',
        conf('r-b1', 'bob', { status: 'pending', row: { ...rowAlice, score: 0.99 } }), 1)
    );
    await expectDenied('a dog the scan did not return is refused', () =>
      pendingBatch(bob, 'bob', 'r-b1',
        conf('r-b1', 'bob', { dogId: 'dog-leaving', status: 'pending' }), 1)
    );
    await expectDenied('the owner field must be the dog\'s owner', () =>
      pendingBatch(bob, 'bob', 'r-b1',
        { ...conf('r-b1', 'bob', { status: 'pending' }), ownerUid: 'bob' }, 1)
    );
    await expectAllowed("someone else's yes waits, pending, and takes one of today's 20", () =>
      pendingBatch(bob, 'bob', 'r-b1', conf('r-b1', 'bob', { status: 'pending' }), 1)
    );
    await expectDenied('a scan is confirmed once', () =>
      pendingBatch(bob, 'bob', 'r-b1', conf('r-b1', 'bob', { status: 'pending' }), 2)
    );
    await expectDenied('the quota cannot be bumped without a new confirmation', () =>
      setDoc(doc(bob, 'confirmQuota', 'bob'), { day: today, count: 2, last: 'r-b1' })
    );
    await expectDenied('a no carries no crop', () =>
      setDoc(doc(bob, 'scanConfirmations', 'r-b2'),
        conf('r-b2', 'bob', { answer: 'no', status: 'approved', withCrop: true }))
    );
    await expectAllowed('a no is approved at once, without review or quota', () =>
      setDoc(doc(bob, 'scanConfirmations', 'r-b2'),
        conf('r-b2', 'bob', { dogId: 'dog-ai', row: rowAi, answer: 'no', status: 'approved' }))
    );
    await expectDenied('an expired receipt is refused', () =>
      setDoc(doc(bob, 'scanConfirmations', 'r-old'),
        conf('r-old', 'bob', { answer: 'no', status: 'approved' }))
    );
    await expectDenied('a 21st pending confirmation in a day is refused', () =>
      pendingBatch(carol, 'carol', 'r-c1', {
        ...conf('r-c1', 'carol', { status: 'pending' }),
      }, 21)
    );
    await expectDenied('a confirmation without a receipt is refused', () =>
      setDoc(doc(bob, 'scanConfirmations', 'r-none'),
        conf('r-none', 'bob', { answer: 'no', status: 'approved' }))
    );

    // --- read: the sender and the admin only (ADR-0037) ---
    await expectAllowed('the sender reads their own pending confirmation', () =>
      getDoc(doc(bob, 'scanConfirmations', 'r-b1'))
    );
    await expectDenied("the owner cannot read someone else's pending yes", () =>
      getDoc(doc(alice, 'scanConfirmations', 'r-b1'))
    );
    await expectDenied("the owner cannot read someone's no", () =>
      getDoc(doc(alice, 'scanConfirmations', 'r-b2'))
    );
    await expectDenied('a stranger cannot read a confirmation', () =>
      getDoc(doc(carol, 'scanConfirmations', 'r-b1'))
    );
    await expectAllowed('the admin reads any confirmation', () =>
      getDoc(doc(admin, 'scanConfirmations', 'r-b2'))
    );
    await expectAllowed("the owner lists their own approved yeses on a dog (Learned photos)", () =>
      getDocs(query(collection(alice, 'scanConfirmations'),
        where('dogId', '==', 'dog-alice'), where('confirmerUid', '==', 'alice'),
        where('answer', '==', 'yes'), where('status', '==', 'approved')))
    );
    await expectDenied("the owner cannot list others' yeses on their dogs", () =>
      getDocs(query(collection(alice, 'scanConfirmations'),
        where('ownerUid', '==', 'alice'), where('answer', '==', 'yes'),
        where('status', '==', 'approved')))
    );
    await expectAllowed('the admin lists pending confirmations', () =>
      getDocs(query(collection(admin, 'scanConfirmations'), where('status', '==', 'pending')))
    );

    // --- review: the admin only, whatever config says ---
    const review = (status, uid) => ({
      status, reviewedBy: uid, reviewedAt: serverTimestamp(),
    });
    await expectDenied('the sender cannot review their own confirmation', () =>
      updateDoc(doc(bob, 'scanConfirmations', 'p-1'), review('approved', 'bob'))
    );
    await expectDenied('the owner cannot review', () =>
      updateDoc(doc(alice, 'scanConfirmations', 'p-1'), review('approved', 'alice'))
    );
    await expectDenied('a rejection must remove the crop', () =>
      updateDoc(doc(admin, 'scanConfirmations', 'p-1'), review('rejected', 'root'))
    );
    await expectAllowed('the admin rejects, removing the crop', () =>
      updateDoc(doc(admin, 'scanConfirmations', 'p-1'),
        { ...review('rejected', 'root'), crop: deleteField() })
    );
    await expectDenied('a review cannot change what was confirmed', () =>
      updateDoc(doc(admin, 'scanConfirmations', 'p-2'),
        { ...review('approved', 'root'), dogId: 'dog-ai' })
    );
    await expectDenied('a review must name its reviewer', () =>
      updateDoc(doc(admin, 'scanConfirmations', 'p-2'), review('approved', 'alice'))
    );
    await expectDenied('approving an answer without the opt-in must remove the crop (ADR-0040)', () =>
      updateDoc(doc(admin, 'scanConfirmations', 'p-2'), review('approved', 'root'))
    );
    await expectAllowed('the admin approves, removing the crop', () =>
      updateDoc(doc(admin, 'scanConfirmations', 'p-2'),
        { ...review('approved', 'root'), crop: deleteField() })
    );
    await expectDenied('a decided confirmation cannot be reviewed again', () =>
      updateDoc(doc(admin, 'scanConfirmations', 'p-2'),
        { ...review('rejected', 'root'), crop: deleteField() })
    );
    await expectDenied('nobody edits a confirmation outside review', () =>
      updateDoc(doc(alice, 'scanConfirmations', 'r-a1'), { dogId: 'dog-ai' })
    );
    await expectDenied('a client cannot write learned', () =>
      updateDoc(doc(admin, 'scanConfirmations', 'r-a1'), { learned: { modelId: 'm' } })
    );
    await expectDenied("the owner cannot read someone else's approved yes either", () =>
      getDoc(doc(alice, 'scanConfirmations', 'p-2'))
    );

    // A leftover reviewer setting changes nothing: the rules no longer read it.
    await setReviewer('owner');
    await expectDenied('the owner cannot review even if config says owner', () =>
      updateDoc(doc(alice, 'scanConfirmations', 'p-3'), review('approved', 'alice'))
    );
    await expectDenied('the owner cannot read pending even if config says owner', () =>
      getDoc(doc(alice, 'scanConfirmations', 'p-3'))
    );
    await expectAllowed('the admin still reviews if config says owner', () =>
      updateDoc(doc(admin, 'scanConfirmations', 'p-3'),
        { ...review('approved', 'root'), crop: deleteField() })
    );

    // --- delete ---
    await expectDenied('a stranger cannot delete a confirmation', () =>
      deleteDoc(doc(carol, 'scanConfirmations', 'p-2'))
    );
    await expectDenied("the owner cannot delete someone else's confirmation", () =>
      deleteDoc(doc(alice, 'scanConfirmations', 'p-2'))
    );
    await expectAllowed('the sender deletes their own confirmation', () =>
      deleteDoc(doc(bob, 'scanConfirmations', 'r-b2'))
    );
    await expectAllowed('the admin deletes any confirmation', () =>
      deleteDoc(doc(admin, 'scanConfirmations', 'p-1'))
    );

    // --- picks (ADR-0038) ---
    {
      const areaRow = { score: 0.41, breedAgreement: 0.2 };
      const bareRow = { score: null, breedAgreement: null };
      const pickReceipt = (uid, extra = {}) => ({
        ...receipt(uid, { 'dog-alice': rowAlice }),
        cropSha256: sha256(2000),
        area: { 'dog-alice': { score: 0.88, breedAgreement: 0.5 }, 'dog-ai': areaRow },
        topDogId: 'dog-alice',
        topScore: 0.91,
        modelId: 'm-test',
        ...extra,
      });
      const badCrop = Bytes.fromUint8Array(new Uint8Array(2000).fill(8));
      const yesPick = { shownCount: 5, pickedIndex: 1, topShown: true, topDogId: 'dog-alice',
        topScore: 0.91, modelId: 'm-test', appVersion: '1.0.0+42' };
      const nonePick = { shownCount: 5, topDogId: 'dog-alice', topScore: 0.91,
        modelId: 'm-test', appVersion: '1.0.0+42' };
      const yes = (scanId, uid, { dogId = 'dog-alice', row = rowAlice, pick = {}, ...over } = {}) => ({
        ...conf(scanId, uid, { dogId, row, status: 'pending' }),
        pick: { ...yesPick, ...pick },
        ...over,
      });
      const none = (scanId, uid, { pick = {}, ...over } = {}) => ({
        confirmerUid: uid,
        answer: 'none',
        status: 'approved',
        scan: scanOf(scanId, { score: null, rank: null, breedAgreement: null }),
        pick: { ...nonePick, ...pick },
        createdAt: serverTimestamp(),
        ...over,
      });
      const without = (o, key) => {
        const copy = { ...o };
        delete copy[key];
        return copy;
      };
      const setNone = (id, data) => setDoc(doc(bob, 'scanConfirmations', id), data);
      const areaOf200 = { 'dog-ai': areaRow };
      for (let i = 0; i < 199; i++) {
        areaOf200[`dog-${String(i).padStart(16, '0')}`] = { score: 0.123456789, breedAgreement: 0.25 };
      }

      await testEnv.withSecurityRulesDisabled(async (ctx) => {
        const db = ctx.firestore();
        for (const id of ['k-y1', 'k-y2', 'k-y3', 'k-t1', 'k-n1', 'k-n2']) {
          await setDoc(doc(db, 'scanReceipts', id), pickReceipt('bob'));
        }
        await setDoc(doc(db, 'scanReceipts', 'k-cap'), pickReceipt('bob', { rows: {}, area: areaOf200 }));
        await setDoc(doc(db, 'scanReceipts', 'k-bare'), pickReceipt('bob',
          { rows: {}, area: { 'dog-ai': bareRow }, topDogId: null, topScore: null }));
        await setDoc(doc(db, 'scanReceipts', 'k-old'),
          { ...pickReceipt('bob'), expireAt: Timestamp.fromMillis(Date.now() - HOUR) });
        await setDoc(doc(db, 'scanReceipts', 'k-a1'), pickReceipt('alice'));
        for (const id of ['k-nopick', 'k-plain']) {
          await setDoc(doc(db, 'scanReceipts', id), receipt('bob', { 'dog-alice': rowAlice }));
        }
        await setDoc(doc(db, 'scanReceipts', 'k-c1'), pickReceipt('carol'));
        // pick=2 (ADR-0044): no AI numbers, the area by distance.
        for (const id of ['k-ar1', 'k-ar2', 'k-ar3', 'k-ar4']) {
          await setDoc(doc(db, 'scanReceipts', id), pickReceipt('bob', {
            mode: 'area', rows: {}, area: { 'dog-ai': bareRow },
            topDogId: null, topScore: null, modelId: null }));
        }
        await setDoc(doc(db, 'scanReceipts', 'k-p1met'), pickReceipt('bob'));
        for (const [id, owner] of [['dog-met', 'alice'], ['dog-far', 'alice'], ['dog-bobs', 'bob']]) {
          await setDoc(doc(db, 'dogs', id), { name: id, status: 'active', registeredBy: owner });
        }
        await setDoc(doc(db, 'meets', 'bob_dog-met'), { uid: 'bob', dogId: 'dog-met' });
        await setDoc(doc(db, 'meets', 'alice_dog-far'), { uid: 'alice', dogId: 'dog-far' });
        for (const n of [150000, 150001]) {
          await setDoc(doc(db, 'scanReceipts', `k-size${n}`),
            pickReceipt('bob', { cropSha256: sha256(n) }));
        }
        await setDoc(doc(db, 'confirmQuota', 'bob'), { day: today, count: 1, last: 'r-b1' });
        await setDoc(doc(db, 'confirmQuota', 'alice'), { day: today - 1, count: 3, last: 'x' });
        const at = (ms) => Timestamp.fromMillis(Date.now() - ms);
        await setDoc(doc(db, 'scanConfirmations', 'k-nold'), none('k-nold', 'alice', { createdAt: at(25 * HOUR) }));
        await setDoc(doc(db, 'scanConfirmations', 'k-nnew'), none('k-nnew', 'alice', { createdAt: at(HOUR) }));
        await setDoc(doc(db, 'scanConfirmations', 'k-nbob'), none('k-nbob', 'bob', { createdAt: at(HOUR) }));
      });

      // Each broken in exactly one way; the same batch without the break passes below.
      const badYes = [
        ['approved instead of pending', { status: 'approved' }],
        ['trainingOk false (it is true or absent)', { trainingOk: false }],
        ['trainingOk that is not a bool', { trainingOk: 'true' }],
        ['trainingOk inside pick', { pick: { trainingOk: true } }],
        ['an extra field', { note: 'hi' }],
        ['an extra pick field (shown ids)', { pick: { shownIds: ['dog-alice'] } }],
        ['a pickedIndex past the list', { pick: { pickedIndex: 5 } }],
        ['a negative pickedIndex', { pick: { pickedIndex: -1 } }],
        ['a fractional pickedIndex', { pick: { pickedIndex: 0.5 } }],
        ['nothing shown', { pick: { shownCount: 0, pickedIndex: 0 } }],
        ['more than 7 shown', { pick: { shownCount: 8 } }],
        ['topShown that is not a bool', { pick: { topShown: 'yes' } }],
        ['another top dog than the receipt', { pick: { topDogId: 'dog-ai' } }],
        ['another top score than the receipt', { pick: { topScore: 0.5 } }],
        ['another model than the receipt', { pick: { modelId: 'm-other' } }],
        ['a long appVersion', { pick: { appVersion: 'v'.repeat(33) } }],
        ['no crop', { crop: deleteField() }],
        ["another photo than the scan's", { crop: badCrop }],
        ['another owner', { ownerUid: 'bob' }],
        ['a dog outside rows and area', { dogId: 'dog-leaving' }],
        ['another rank', { row: { ...rowAlice, rank: 2 } }],
        ["the area's score where a row exists", { row: { ...rowAlice, score: 0.88 } }],
        ['a scan with a missing key', { scan: without(scanOf('k-y1', rowAlice), 'rank') }],
        ['a scan with an extra key', { scan: { ...scanOf('k-y1', rowAlice), geohash: 'tdr1y' } }],
        ['a scan naming another scanId', { scan: scanOf('k-y2', rowAlice) }],
        ['the answer no', { answer: 'no' }],
      ];
      for (const [what, change] of badYes) {
        let data = yes('k-y1', 'bob', change);
        if (what === 'no crop') data = without(data, 'crop');
        await expectDenied(`a pick with ${what} is refused`, () =>
          pendingBatch(bob, 'bob', 'k-y1', data, 2)
        );
      }
      for (const key of Object.keys(yesPick)) {
        await expectDenied(`a pick without ${key} is refused`, () =>
          pendingBatch(bob, 'bob', 'k-y1',
            { ...yes('k-y1', 'bob'), pick: without(yesPick, key) }, 2)
        );
      }
      await expectDenied('a pick without the quota write is refused', () =>
        setDoc(doc(bob, 'scanConfirmations', 'k-y1'), yes('k-y1', 'bob'))
      );
      await expectDenied('a pick on an expired receipt is refused', () =>
        pendingBatch(bob, 'bob', 'k-old', yes('k-old', 'bob'), 2)
      );
      await expectDenied("a pick on someone else's receipt is refused", () =>
        pendingBatch(bob, 'bob', 'k-a1', yes('k-a1', 'bob'), 2)
      );
      await expectDenied('a pick on a scan that was not a pick scan is refused', () =>
        pendingBatch(bob, 'bob', 'k-nopick', yes('k-nopick', 'bob'), 2)
      );
      await expectDenied('a pick with a crop over 150000 bytes is refused', () =>
        pendingBatch(bob, 'bob', 'k-size150001', yes('k-size150001', 'bob', { crop: crop(150001) }), 2)
      );
      await expectDenied('a pick past the daily 20 is refused', () =>
        pendingBatch(carol, 'carol', 'k-c1', yes('k-c1', 'carol'), 21)
      );
      await expectAllowed('a pick of a candidate waits, with the row\'s numbers', () =>
        pendingBatch(bob, 'bob', 'k-y1', yes('k-y1', 'bob'), 2)
      );
      await expectDenied('a scan is picked once', () =>
        pendingBatch(bob, 'bob', 'k-y1', yes('k-y1', 'bob'), 3)
      );
      await expectDenied('an area pick cannot claim a rank', () =>
        pendingBatch(bob, 'bob', 'k-y2',
          yes('k-y2', 'bob', { dogId: 'dog-ai', row: { ...areaRow, rank: 1 } }), 3)
      );
      await expectAllowed('a pick of an area dog has no rank', () =>
        pendingBatch(bob, 'bob', 'k-y2',
          yes('k-y2', 'bob', { dogId: 'dog-ai', row: { ...areaRow, rank: null } }), 3)
      );
      await expectAllowed('an area dog without photos has no score, and no guess at all is fine', () =>
        pendingBatch(bob, 'bob', 'k-bare',
          yes('k-bare', 'bob', { dogId: 'dog-ai', row: { ...bareRow, rank: null },
            pick: { topDogId: null, topScore: null, topShown: false } }), 4)
      );
      await expectAllowed('a pick from an area of 200 dogs', () =>
        pendingBatch(bob, 'bob', 'k-cap',
          yes('k-cap', 'bob', { dogId: 'dog-ai', row: { ...areaRow, rank: null } }), 5)
      );
      await expectDenied("the owner's own pick is not approved at once", () =>
        setDoc(doc(alice, 'scanConfirmations', 'k-a1'), yes('k-a1', 'alice', { status: 'approved' }))
      );
      await expectAllowed("the owner's own pick waits too", () =>
        pendingBatch(alice, 'alice', 'k-a1', yes('k-a1', 'alice'), 1)
      );
      await expectAllowed('a pick with the opt-in (ADR-0039)', () =>
        pendingBatch(bob, 'bob', 'k-t1', yes('k-t1', 'bob', { trainingOk: true }), 6)
      );
      await expectDenied('a yes without pick cannot carry the opt-in', () =>
        pendingBatch(bob, 'bob', 'k-plain',
          { ...conf('k-plain', 'bob', { status: 'pending' }), trainingOk: true }, 7)
      );
      await expectDenied('a yes without pick cannot answer a pick scan', () =>
        pendingBatch(bob, 'bob', 'k-y3', conf('k-y3', 'bob', { status: 'pending' }), 7)
      );
      await expectDenied('a no without pick cannot answer a pick scan', () =>
        setDoc(doc(bob, 'scanConfirmations', 'k-y3'),
          conf('k-y3', 'bob', { answer: 'no', status: 'approved' }))
      );
      await expectAllowed('the same yes on a scan that was not a pick scan', () =>
        pendingBatch(bob, 'bob', 'k-plain', conf('k-plain', 'bob', { status: 'pending' }), 7)
      );
      await expectAllowed('a pick with a crop of exactly 150000 bytes', () =>
        pendingBatch(bob, 'bob', 'k-size150000', yes('k-size150000', 'bob', { crop: crop(150000) }), 8)
      );

      // --- area picks (ADR-0044): the area, your own dogs, the dogs you met ---
      const nothingScored = { score: null, rank: null, breedAgreement: null };
      const areaYes = (scanId, dogId, ownerUid = 'alice') =>
        yes(scanId, 'bob', { dogId, row: nothingScored, ownerUid,
          pick: { topDogId: null, topScore: null, topShown: false, modelId: null } });
      await expectDenied('an area pick of a dog outside the area that is not yours or met', () =>
        pendingBatch(bob, 'bob', 'k-ar1', areaYes('k-ar1', 'dog-far'), 9)
      );
      await expectDenied('an area pick of a met dog cannot carry a score', () =>
        pendingBatch(bob, 'bob', 'k-ar1', { ...areaYes('k-ar1', 'dog-met'),
          scan: scanOf('k-ar1', { score: 0.5, rank: null, breedAgreement: null }) }, 9)
      );
      await expectDenied("an area pick of your own dog with another owner is refused", () =>
        pendingBatch(bob, 'bob', 'k-ar1', areaYes('k-ar1', 'dog-bobs', 'alice'), 9)
      );
      await expectDenied('a pick=1 scan still needs the dog in its rows or area', () =>
        pendingBatch(bob, 'bob', 'k-p1met', yes('k-p1met', 'bob', { dogId: 'dog-met',
          row: nothingScored }), 9)
      );
      await expectAllowed('an area pick of an area dog, no numbers at all', () =>
        pendingBatch(bob, 'bob', 'k-ar1', areaYes('k-ar1', 'dog-ai'), 9)
      );
      await expectAllowed('an area pick of a dog you met, wherever it is', () =>
        pendingBatch(bob, 'bob', 'k-ar2', areaYes('k-ar2', 'dog-met'), 10)
      );
      await expectAllowed('an area pick of your own dog, wherever it is', () =>
        pendingBatch(bob, 'bob', 'k-ar3', areaYes('k-ar3', 'dog-bobs', 'bob'), 11)
      );
      await expectAllowed('a none on an area scan', () =>
        setNone('k-ar4', none('k-ar4', 'bob', { pick: { topDogId: null, topScore: null,
          modelId: null } }))
      );

      const badNone = [
        ['a dog', { dogId: 'dog-alice' }],
        ['an owner', { ownerUid: 'alice' }],
        ['a crop', { crop: crop() }],
        ['the opt-in', { trainingOk: true }],
        ['status pending', { status: 'pending' }],
        ['a newDogId from the start', { newDogId: 'dog-ai' }],
        ['a position', { pick: { pickedIndex: 0 } }],
        ['topShown', { pick: { topShown: false } }],
        ['shown ids', { pick: { shownIds: [] } }],
        ['more than 7 shown', { pick: { shownCount: 8 } }],
        ['another top dog', { pick: { topDogId: 'dog-ai' } }],
        ['another top score', { pick: { topScore: 0.1 } }],
        ['another model', { pick: { modelId: 'm-other' } }],
        ['a score in its scan', { scan: scanOf('k-n1', rowAlice) }],
        ['another person', { confirmerUid: 'alice' }],
      ];
      for (const [what, change] of badNone) {
        await expectDenied(`a none with ${what} is refused`, () =>
          setNone('k-n1', none('k-n1', 'bob', change))
        );
      }
      for (const key of Object.keys(nonePick)) {
        await expectDenied(`a none without ${key} is refused`, () =>
          setNone('k-n1', { ...none('k-n1', 'bob'), pick: without(nonePick, key) })
        );
      }
      await expectDenied('a none without pick is refused', () =>
        setNone('k-n1', without(none('k-n1', 'bob'), 'pick'))
      );
      await expectDenied('a none on an expired receipt is refused', () =>
        setNone('k-old', none('k-old', 'bob'))
      );
      await expectDenied('a none on a scan that was not a pick scan is refused', () =>
        setNone('k-nopick', none('k-nopick', 'bob'))
      );
      await expectAllowed('a none is stored at once, without review or quota', () =>
        setNone('k-n1', none('k-n1', 'bob'))
      );
      await expectAllowed('a none with nobody shown', () =>
        setNone('k-n2', none('k-n2', 'bob', { pick: { shownCount: 0 } }))
      );

      const link = (db, id, data) => updateDoc(doc(db, 'scanConfirmations', id), data);
      await expectDenied('a none cannot be linked to a dog someone else registered', () =>
        link(bob, 'k-nbob', { newDogId: 'dog-alice' })
      );
      await expectDenied('a none cannot be linked to a dog that does not exist', () =>
        link(alice, 'k-nnew', { newDogId: 'dog-nowhere' })
      );
      await expectDenied("someone else's none cannot be linked", () =>
        link(alice, 'k-nbob', { newDogId: 'dog-alice' })
      );
      await expectDenied('a link changes nothing else', () =>
        link(alice, 'k-nnew', { newDogId: 'dog-alice', answer: 'yes' })
      );
      await expectDenied('a none older than a day cannot be linked', () =>
        link(alice, 'k-nold', { newDogId: 'dog-alice' })
      );
      await expectDenied('a yes cannot be linked', () =>
        link(alice, 'k-a1', { newDogId: 'dog-alice' })
      );
      await expectAllowed('the person links their none to the dog they registered', () =>
        link(alice, 'k-nnew', { newDogId: 'dog-alice' })
      );
      await expectDenied('a link is made once', () =>
        link(alice, 'k-nnew', { newDogId: 'dog-ai' })
      );
      await expectAllowed('the person lists their own answers, newest first', () =>
        getDocs(query(collection(bob, 'scanConfirmations'),
          where('confirmerUid', '==', 'bob')))
      );
      await expectDenied('approving a pick without the opt-in cannot keep its crop', () =>
        link(admin, 'k-y1', review('approved', 'root'))
      );
      await expectDenied('a review cannot add the opt-in', () =>
        link(admin, 'k-y1', { ...review('approved', 'root'), trainingOk: true })
      );
      await expectDenied('the person cannot add the opt-in later', () =>
        link(bob, 'k-y1', { trainingOk: true })
      );
      await expectAllowed('the admin approves a pick without the opt-in, crop gone', () =>
        link(admin, 'k-y1', { ...review('approved', 'root'), crop: deleteField() })
      );
      await expectDenied('approving a pick with the opt-in cannot drop its crop', () =>
        link(admin, 'k-t1', { ...review('approved', 'root'), crop: deleteField() })
      );
      await expectDenied('a review cannot take the opt-in away', () =>
        link(admin, 'k-t1', { ...review('approved', 'root'), trainingOk: deleteField() })
      );
      await expectAllowed('the admin approves a pick with the opt-in, crop kept', () =>
        link(admin, 'k-t1', review('approved', 'root'))
      );
      await expectAllowed('the admin rejects a pick, crop gone', () =>
        link(admin, 'k-y2', { ...review('rejected', 'root'), crop: deleteField() })
      );
      await testEnv.withSecurityRulesDisabled((ctx) =>
        setDoc(doc(ctx.firestore(), 'confirmQuota', 'bob'), { day: today, count: 1, last: 'r-b1' })
      );
    }

    // --- the app's own writes ---
    // tools/fixtures/app_writes.json is what pickCreate, quotaUpdate and
    // reviewUpdate produce: app/test/data/rules_fixture_test.dart fails if it
    // isn't. Nothing here is written by hand except the receipts.
    {
      const fixture = JSON.parse(
        fs.readFileSync(path.join(__dirname, 'fixtures', 'app_writes.json'), 'utf8'));
      const revive = (v) => {
        if (Array.isArray(v)) return v.map(revive);
        if (v === null || typeof v !== 'object') return v;
        switch (v.$) {
          case 'serverTimestamp': return serverTimestamp();
          case 'delete': return deleteField();
          case 'bytes': return Bytes.fromBase64String(v.base64);
          case undefined:
            return Object.fromEntries(Object.entries(v).map(([k, x]) => [k, revive(x)]));
          default: throw new Error(`unknown fixture value ${v.$}`);
        }
      };
      const cropSha256 = crypto.createHash('sha256')
        .update(Buffer.from(fixture.crop.base64, 'base64')).digest('hex');
      const scored = {
        rows: { 'dog-alice': rowAlice },
        area: { 'dog-alice': { score: 0.88, breedAgreement: 0.5 },
          'dog-ai': { score: 0.41, breedAgreement: 0.2 } },
        topDogId: 'dog-alice',
        topScore: 0.91,
      };
      const nothing = { score: null, breedAgreement: null };
      const unscored = {
        rows: {},
        area: { 'dog-alice': nothing, 'dog-ai': nothing },
        topDogId: null,
        topScore: null,
      };
      const creates = Object.entries(fixture.creates);
      await testEnv.withSecurityRulesDisabled(async (ctx) => {
        const db = ctx.firestore();
        for (const uid of ['dave', 'alice']) await deleteDoc(doc(db, 'confirmQuota', uid));
        for (const [id, { data }] of creates) {
          await setDoc(doc(db, 'scanReceipts', id), {
            ...receipt(data.confirmerUid, {}),
            ...(data.pick.topDogId === null ? unscored : scored),
            cropSha256,
            modelId: 'm-test',
          });
        }
      });
      for (const [id, { data, quota }] of creates) {
        const db = testEnv.authenticatedContext(data.confirmerUid).firestore();
        // A copy that does not match the receipt first, so a pass means something.
        const write = (d) => {
          const b = writeBatch(db);
          b.set(doc(db, 'scanConfirmations', id), revive(d));
          if (quota) b.set(doc(db, 'confirmQuota', data.confirmerUid), { ...quota, day: today });
          return b.commit();
        };
        await expectDenied(`the app's write ${id} with another model is refused`, () =>
          write({ ...data, pick: { ...data.pick, modelId: 'm-other' } })
        );
        await expectAllowed(`the app's write ${id}`, () => write(data));
      }
      for (const [id, data] of Object.entries(fixture.reviews)) {
        await expectAllowed(`the app's review of ${id}`, () =>
          updateDoc(doc(admin, 'scanConfirmations', id), revive(data))
        );
      }
      await expectAllowed('a none is linked as the app does it', async () => {
        await testEnv.withSecurityRulesDisabled((ctx) => setDoc(
          doc(ctx.firestore(), 'dogs', 'dog-dave'), { registeredBy: 'dave', status: 'active' }));
        await updateDoc(
          doc(testEnv.authenticatedContext('dave').firestore(), 'scanConfirmations', 'f-none'),
          { newDogId: 'dog-dave' });
      });
    }

    // --- quota, receipts, config ---
    await expectAllowed('a person reads their own quota', () =>
      getDoc(doc(bob, 'confirmQuota', 'bob'))
    );
    await expectDenied("a person cannot read someone else's quota", () =>
      getDoc(doc(alice, 'confirmQuota', 'bob'))
    );
    await expectAllowed('a person deletes their own quota (account deletion)', () =>
      deleteDoc(doc(bob, 'confirmQuota', 'bob'))
    );
    await expectDenied('receipts are closed to clients (read)', () =>
      getDoc(doc(bob, 'scanReceipts', 'r-b1'))
    );
    await expectDenied('receipts are closed to clients (write)', () =>
      setDoc(doc(bob, 'scanReceipts', 'r-new'), receipt('bob', { 'dog-alice': rowAlice }))
    );
    await expectDenied('config is closed to clients (read)', () =>
      getDoc(doc(bob, 'config', 'confirmations'))
    );
    await expectDenied('no client writes config, admin included', () =>
      setDoc(doc(admin, 'config', 'confirmations'), { reviewer: 'owner' })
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
