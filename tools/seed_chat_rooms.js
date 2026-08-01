#!/usr/bin/env node
/**
 * Seeds the Paw Pack Chat rooms (F-015 / ADR-0018).
 *
 * Rooms are a curated constant, not user-created space (ADR-0018 invariant 6),
 * so `firestore.rules` denies every client write to `chatRooms`. That makes
 * seeding a privileged job — this script.
 *
 * Idempotent: room IDs are stable slugs and writes are merges, so re-running
 * updates copy without duplicating rooms or touching their messages.
 *
 * ON ROOM COUNT. This file used to carry five rooms and the note "five rooms
 * with people in them beat thirty empty ones". That instinct is still right and
 * it is still the risk: ADR-0018's revisit trigger (c) is *"the pilot shows
 * rooms sit empty — delete it and take the principle back"*, and room count is
 * the single biggest lever on it. The set was widened to thirteen on 2026-08-01
 * at the owner's request, with the balance deliberately tilted toward
 * **category** rooms over breed rooms, because a category room draws from every
 * dog in the neighbourhood while a breed room only fills where that breed
 * actually lives. In India that asymmetry is severe — Indies dominate, and a
 * wall of Western pedigree rooms would sit empty *and* read as the
 * "unknown-breed fallback" framing Principle 4 exists to reject.
 *
 * If the pilot shows empty rooms, shrink this list before concluding anything
 * about the feature.
 *
 * Usage:
 *   node tools/seed_chat_rooms.js --project pawid-app-prod2 [--dry-run]
 *
 * Credentials, in order of preference:
 *   1. Application Default Credentials  (`gcloud auth application-default login`)
 *   2. --rest, using `gcloud auth print-access-token`
 * The REST path exists because ADC needs an interactive browser login that an
 * automated session cannot complete, while a plain `gcloud` login — which the
 * machine already has — is enough to write Firestore directly. Both paths write
 * the same documents through the same merge semantics.
 */

const { execFileSync } = require('child_process');

const args = process.argv.slice(2);
const dryRun = args.includes('--dry-run');
const useRest = args.includes('--rest');
const projectIdx = args.indexOf('--project');
const projectId =
  projectIdx !== -1 ? args[projectIdx + 1] : process.env.GCLOUD_PROJECT || 'pawid-app-dev2';

/**
 * The room set. `sortOrder` is fixed presentation order — NOT activity ranking
 * (ADR-0018 invariant 4: no feed, no ranking).
 *
 * Indies lead, deliberately: Principle 4 makes the Indian Pariah and street
 * mixes the primary subject, not an "unknown breed" fallback. `breedId` links
 * to `breeds/{breedId}` where the knowledge base has an entry — every breedId
 * below is present in `app/assets/breeds/breed_knowledge.json`, and a room
 * pointing at a missing entry would render a dead link in the app.
 *
 * Emoji are restricted to long-established codepoints on purpose: the bone
 * glyph 🦴 is missing from Flutter web's bundled Noto subset and rendered as a
 * tofu box (2026-07-16). Anything newer than Unicode 9 is a gamble here.
 */
const ROOMS = [
  // ---- Breed rooms -------------------------------------------------------
  {
    id: 'indie',
    name: 'Indie Pack',
    description: 'Indian Pariah dogs and the street mixes we all know best.',
    emoji: '🐕',
    breedId: 'indie',
    sortOrder: 1,
  },
  {
    id: 'labrador',
    name: 'Labrador Lounge',
    description: 'Labs, and the people who feed them too much.',
    emoji: '🐶',
    breedId: 'labrador-retriever',
    sortOrder: 2,
  },
  {
    id: 'german-shepherd',
    name: 'Shepherd Squad',
    description: 'German Shepherds and their shepherd-ish cousins.',
    emoji: '🐺',
    breedId: 'german-shepherd',
    sortOrder: 3,
  },
  {
    id: 'spitz-pom',
    name: 'Spitz & Poms',
    description: 'Small, loud, and completely in charge.',
    emoji: '✨',
    breedId: 'pomeranian',
    sortOrder: 4,
  },
  {
    id: 'pug',
    name: 'Pug Life',
    description: 'Flat faces, big personalities, and a lot of snoring.',
    emoji: '🐽',
    breedId: 'pug',
    sortOrder: 5,
  },
  {
    id: 'golden',
    name: 'Golden Hour',
    description: 'Golden Retrievers and everyone who thinks they are one.',
    emoji: '🌾',
    breedId: 'golden-retriever',
    sortOrder: 6,
  },
  {
    id: 'beagle',
    name: 'Beagle Brigade',
    description: 'Noses first, questions later.',
    emoji: '👃',
    breedId: 'beagle',
    sortOrder: 7,
  },

  // ---- Category rooms ----------------------------------------------------
  // These carry no breedId: they are for everyone, which is the point. They
  // are the half of the room set least likely to sit empty.
  {
    id: 'street-care',
    name: 'Street Care Circle',
    description:
      'Feeding spots, water bowls, shade, and sterilisation drives — the everyday work.',
    emoji: '🍚',
    sortOrder: 8,
  },
  {
    id: 'puppies',
    name: 'Puppy Days',
    description: 'New arrivals in the lane, and how to keep them safe.',
    emoji: '🍼',
    sortOrder: 9,
  },
  {
    id: 'seniors',
    name: 'Grey Muzzles',
    description: 'Older dogs, slower walks, and the ones who have seen it all.',
    emoji: '🌙',
    sortOrder: 10,
  },
  {
    id: 'care-worries',
    name: 'Care & Worries',
    description:
      'Share what you are seeing and what helped. Not a substitute for a vet — if a dog is hurt or ill, please call one.',
    emoji: '💚',
    sortOrder: 11,
  },
  {
    id: 'monsoon-summer',
    name: 'Monsoon & Summer',
    description: 'Heat, rain, ticks, and shelter — the seasons street dogs feel most.',
    emoji: '☀️',
    sortOrder: 12,
  },
  {
    id: 'everyone',
    name: 'Every Other Pup',
    description: "Mixes, rare breeds, and anyone who doesn't fit a room yet.",
    emoji: '🐾',
    sortOrder: 13,
  },
];

/** Firestore REST encodes every value with its type. */
function toRestValue(v) {
  if (typeof v === 'string') return { stringValue: v };
  if (typeof v === 'number' && Number.isInteger(v)) return { integerValue: String(v) };
  if (typeof v === 'number') return { doubleValue: v };
  if (typeof v === 'boolean') return { booleanValue: v };
  throw new Error(`unsupported field type for value: ${JSON.stringify(v)}`);
}

async function seedViaRest() {
  const token = execFileSync('gcloud', ['auth', 'print-access-token'], {
    encoding: 'utf8',
  }).trim();
  const base = `https://firestore.googleapis.com/v1/projects/${projectId}/databases/(default)/documents/chatRooms`;

  for (const { id, ...data } of ROOMS) {
    const fields = Object.fromEntries(
      Object.entries(data).map(([k, v]) => [k, toRestValue(v)])
    );
    // updateMask makes this a merge, matching the Admin SDK path: re-running
    // updates copy and never clobbers a room's messages subcollection.
    const mask = Object.keys(fields)
      .map((k) => `updateMask.fieldPaths=${encodeURIComponent(k)}`)
      .join('&');
    const res = await fetch(`${base}/${id}?${mask}`, {
      method: 'PATCH',
      headers: {
        Authorization: `Bearer ${token}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({ fields }),
    });
    if (!res.ok) {
      throw new Error(`${id}: ${res.status} ${await res.text()}`);
    }
    console.log(`  ✓ ${id}`);
  }
}

async function seedViaAdmin() {
  const admin = require('firebase-admin');
  admin.initializeApp({ projectId });
  const db = admin.firestore();

  const batch = db.batch();
  for (const { id, ...data } of ROOMS) {
    // merge: re-running updates copy, never clobbers a room's messages.
    batch.set(db.collection('chatRooms').doc(id), data, { merge: true });
  }
  await batch.commit();
}

async function main() {
  console.log(`${dryRun ? '[dry run] ' : ''}Seeding ${ROOMS.length} rooms → ${projectId}`);

  if (dryRun) {
    for (const room of ROOMS) {
      console.log(`  ${room.emoji}  ${room.id.padEnd(16)} ${room.name}`);
    }
    console.log('\nNothing written (--dry-run).');
    return;
  }

  if (useRest) {
    await seedViaRest();
  } else {
    await seedViaAdmin();
  }

  console.log(`✅ Seeded ${ROOMS.length} rooms.`);
  console.log(
    'Rooms are readable only by signed-in users, so nothing appears in the app\n' +
      'until an auth provider is enabled on the project.'
  );
}

main().catch((err) => {
  console.error('Seeding failed:', err.message);
  if (!useRest && /credential|default/i.test(err.message)) {
    console.error(
      '\nNo application-default credentials. Either run\n' +
        '  gcloud auth application-default login\n' +
        'or re-run this with --rest to use your normal gcloud login instead.'
    );
  }
  process.exit(1);
});
