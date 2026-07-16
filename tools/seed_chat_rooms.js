#!/usr/bin/env node
/**
 * Seeds the Paw Pack Chat rooms (F-015 / ADR-0018).
 *
 * Rooms are a curated constant, not user-created space (ADR-0018 invariant 6),
 * so `firestore.rules` denies every client write to `chatRooms`. That makes
 * seeding an Admin-SDK job — this script.
 *
 * Idempotent: room IDs are stable slugs and writes are merges, so re-running
 * updates copy without duplicating rooms or touching their messages.
 *
 * Deliberately few rooms. Five rooms with people in them beat thirty empty
 * ones — an empty room reads as a dead product, and F-015 names that as the
 * feature's likeliest failure mode.
 *
 * Usage:
 *   gcloud auth application-default login      # once, if you haven't
 *   npm install firebase-admin                 # in this folder, or use npx
 *   node tools/seed_chat_rooms.js [--project pawid-app-dev] [--dry-run]
 */

const admin = require('firebase-admin');

const args = process.argv.slice(2);
const dryRun = args.includes('--dry-run');
const projectIdx = args.indexOf('--project');
const projectId =
  projectIdx !== -1 ? args[projectIdx + 1] : process.env.GCLOUD_PROJECT || 'pawid-app-dev';

/**
 * The room set. `sortOrder` is fixed presentation order — NOT activity ranking
 * (ADR-0018 invariant 4: no feed, no ranking).
 *
 * Indies lead, deliberately: Principle 4 makes the Indian Pariah and street
 * mixes the primary subject, not an "unknown breed" fallback. `breedId` links
 * to `breeds/{breedId}` where the knowledge base has an entry.
 */
const ROOMS = [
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
    // 🐶 not 🦴: the bone glyph is missing from Flutter web's bundled Noto
    // emoji subset and renders as a tofu box in browsers (2026-07-16).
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
    id: 'everyone',
    name: 'Every Other Pup',
    description: "Mixes, rare breeds, and anyone who doesn't fit a room yet.",
    emoji: '🐾',
    sortOrder: 5,
  },
];

async function main() {
  console.log(`${dryRun ? '[dry run] ' : ''}Seeding ${ROOMS.length} rooms → ${projectId}`);

  if (dryRun) {
    for (const room of ROOMS) {
      console.log(`  ${room.emoji}  ${room.id.padEnd(16)} ${room.name}`);
    }
    console.log('\nNothing written (--dry-run).');
    return;
  }

  admin.initializeApp({ projectId });
  const db = admin.firestore();

  const batch = db.batch();
  for (const { id, ...data } of ROOMS) {
    // merge: re-running updates copy, never clobbers a room's messages.
    batch.set(db.collection('chatRooms').doc(id), data, { merge: true });
  }
  await batch.commit();

  console.log(`✅ Seeded ${ROOMS.length} rooms.`);
  console.log(
    'Note: rooms are readable only by signed-in users, so nothing appears in\n' +
      'the app until Anonymous auth is enabled (TD-BETA-AUTH / F015-T8).'
  );
}

main().catch((err) => {
  console.error('Seeding failed:', err.message);
  process.exit(1);
});
