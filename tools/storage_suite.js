#!/usr/bin/env node
/**
 * Hermetic Storage rules suite (sb23 launch review, S3).
 *
 * Runs `storage.rules` against the LOCAL Storage emulator. Run via
 *
 *   cd tools && npm run test:storage
 *
 * The app has not uploaded to Storage since 2026-11-16 (photos are inline in
 * Firestore), so: old dog photos stay readable by anyone, and no client, signed in,
 * guest or signed out, can create, overwrite or delete anything.
 */

const fs = require('node:fs');
const path = require('node:path');
const {
  initializeTestEnvironment,
  assertSucceeds,
  assertFails,
} = require('@firebase/rules-unit-testing');

const results = [];

function record(name, passed, detail) {
  results.push({ name, passed, detail });
  console.log(`${passed ? '✅' : '❌'} ${name}`);
  if (!passed && detail) console.log(`      ↳ ${detail}`);
}

async function expectDenied(name, fn) {
  try {
    await assertFails(fn());
    record(name, true);
  } catch (e) {
    record(name, false, `ALLOWED (or wrong error) — ${e.message || e}`);
  }
}

async function expectAllowed(name, fn) {
  try {
    await assertSucceeds(fn());
    record(name, true);
  } catch (e) {
    record(name, false, `DENIED: ${e.message || e}`);
  }
}

const JPEG = new Uint8Array([0xff, 0xd8, 0xff, 0xe0, 0, 0x10, 0x4a, 0x46, 0x49, 0x46]);
const META = { contentType: 'image/jpeg' };
const OLD = 'dogs/d1/photos/p1.jpg';

/** An upload as a plain Promise (an UploadTask is only thenable). */
const put = (storage, p, meta = META) => storage.ref(p).put(JPEG, meta).then((s) => s);

async function main() {
  const hostPort = process.env.FIREBASE_STORAGE_EMULATOR_HOST;
  if (!hostPort) {
    console.error(
      'FIREBASE_STORAGE_EMULATOR_HOST is not set. Run via `npm run test:storage` ' +
        '(firebase emulators:exec), not directly.'
    );
    process.exit(2);
  }
  const [host, port] = hostPort.replace(/^https?:\/\//, '').split(':');
  const testEnv = await initializeTestEnvironment({
    projectId: 'pawid-rules-test',
    storage: {
      host,
      port: Number(port),
      rules: fs.readFileSync(path.join(__dirname, '..', 'storage.rules'), 'utf8'),
    },
  });
  await testEnv.clearStorage();
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    await put(ctx.storage(), OLD);
    await put(ctx.storage(), 'scans/s1.jpg');
  });

  const owner = testEnv.authenticatedContext('owner', {
    firebase: { sign_in_provider: 'google.com' },
  }).storage();
  const guest = testEnv.authenticatedContext('guest', {
    firebase: { sign_in_provider: 'anonymous' },
  }).storage();
  const nobody = testEnv.unauthenticatedContext().storage();

  console.log('\n— Reading old dog photos —');
  for (const [who, s] of [['signed out', nobody], ['a guest', guest], ['an account', owner]]) {
    await expectAllowed(`${who} can read an old dog photo`, () => s.ref(OLD).getMetadata());
  }

  console.log('\n— No client uploads —');
  for (const [who, s] of [['signed out', nobody], ['a guest', guest], ['an account', owner]]) {
    await expectDenied(`${who} cannot add a photo to a dog`, () => put(s, 'dogs/d1/photos/new.jpg'));
    await expectDenied(`${who} cannot add a nose print`, () => put(s, 'dogs/d1/nose/new.jpg'));
    await expectDenied(`${who} cannot overwrite an old photo`, () => put(s, OLD));
    await expectDenied(`${who} cannot delete an old photo`, () => s.ref(OLD).delete());
    await expectDenied(`${who} cannot upload a non-image`, () =>
      put(s, 'dogs/d1/photos/x.txt', { contentType: 'text/plain' })
    );
  }

  console.log('\n— Everything outside dogs/ is closed —');
  for (const [who, s] of [['signed out', nobody], ['an account', owner]]) {
    await expectDenied(`${who} cannot read a scan`, () => s.ref('scans/s1.jpg').getMetadata());
    await expectDenied(`${who} cannot write elsewhere`, () => put(s, 'anything/x.jpg'));
  }

  await testEnv.cleanup();
  const failed = results.filter((r) => !r.passed);
  console.log('─'.repeat(52));
  console.log(`${results.length - failed.length}/${results.length} checks passed`);
  if (failed.length) {
    console.log('\nFAILED:');
    for (const f of failed) console.log(`  • ${f.name} — ${f.detail}`);
    process.exit(1);
  }
  console.log('storage.rules behaves as specified.');
  process.exit(0);
}

main().catch((e) => {
  console.error('Storage rules suite crashed:', e);
  process.exit(1);
});
