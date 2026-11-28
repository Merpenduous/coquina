// tools/feedback-digest.js: pure parts always run; the end-to-end read needs the Firestore emulator (skips without it).
//   firebase emulators:exec --only firestore,functions,auth --project demo-coquina "npm test"
// Never touches a real project: the e2e run uses --project demo-coquina --emulator.
'use strict';

const { describe, it, before, after } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFileSync } = require('node:child_process');

const { decideTarget, escapeMd, renderDigest, DEFAULT_OUT } = require('../tools/feedback-digest');
const { PROJECT_ID, firestoreEmulator } = require('./helpers');

const SCRIPT = path.join(__dirname, '..', 'tools', 'feedback-digest.js');

describe('feedback-digest guard (pure)', () => {
  it('requires --project and refuses anything but recipe-14bb2 for a real run', () => {
    assert.equal(decideTarget([], {}).ok, false);
    assert.equal(decideTarget(['--project'], {}).ok, false);
    assert.equal(decideTarget(['--project', 'demo-coquina'], {}).ok, false);
    assert.equal(decideTarget(['--project', 'life-ring-sos-89408'], {}).ok, false);
    assert.equal(decideTarget(['--project', 'life-ring-sos-89408', '--emulator'], {}).ok, false);
    assert.equal(decideTarget(['--project', 'some-other'], {}).ok, false);
    assert.equal(decideTarget(['--project', 'some-other', '--emulator'], {}).ok, false);
    const real = decideTarget(['--project', 'recipe-14bb2'], {});
    assert.deepEqual(real, { ok: true, project: 'recipe-14bb2', emulatorHost: null, real: true, out: DEFAULT_OUT });
    assert.match(DEFAULT_OUT.replace(/\\/g, '/'), /Recipe\/Outputs\/feedback\/feedback\.md$/);
  });

  it('a real run is refused while FIRESTORE_EMULATOR_HOST is set; --emulator uses it', () => {
    assert.equal(decideTarget(['--project', 'recipe-14bb2'], { FIRESTORE_EMULATOR_HOST: '127.0.0.1:8080' }).ok, false);
    const e = decideTarget(['--project', 'demo-coquina', '--emulator'], { FIRESTORE_EMULATOR_HOST: '127.0.0.1:9999' });
    assert.equal(e.ok, true);
    assert.equal(e.real, false);
    assert.equal(e.emulatorHost, '127.0.0.1:9999');
    assert.equal(decideTarget(['--emulator', '10.0.0.1:8080', '--project', 'demo-coquina'], {}).emulatorHost, '10.0.0.1:8080');
    assert.equal(decideTarget(['--project', 'demo-coquina', '--emulator'], {}).emulatorHost, '127.0.0.1:8080');
    assert.equal(decideTarget(['--project', 'recipe-14bb2', '--out'], {}).ok, false);
  });

  it('escapes markdown and HTML in message text', () => {
    const s = escapeMd('# Heading\n- item\n1. one\n<script>alert(1)</script> [x](http://evil) *b* `c` a|b');
    assert.ok(!s.includes('<script>'));
    assert.ok(s.includes('&lt;script&gt;'));
    assert.ok(s.startsWith('\\# Heading'));
    assert.ok(s.includes('\n\\- item'));
    assert.ok(s.includes('\n1\\. one'));
    assert.ok(s.includes('\\[x\\]'));
    assert.ok(s.includes('\\*b\\*'));
    assert.ok(s.includes('\\`c\\`'));
    assert.ok(s.includes('a\\|b'));
  });

  it('groups by status (new first) then type (bug, idea, other), newest first, with ids', () => {
    const t = (iso) => new Date(iso);
    const docs = [
      { id: 'old-bug', data: { status: 'new', type: 'bug', message: 'old', createdAt: t('2026-11-20T10:00:00Z') } },
      { id: 'done-idea', data: { status: 'done', type: 'idea', message: 'shipped', createdAt: t('2026-11-22T10:00:00Z') } },
      { id: 'new-idea', data: { status: 'new', type: 'idea', message: 'idea', createdAt: t('2026-11-21T10:00:00Z') } },
      { id: 'new-bug', data: { status: 'new', type: 'bug', message: 'new', createdAt: t('2026-11-23T10:00:00Z'), uid: 'u1', email: 'a@example.com' } },
      { id: 'other1', data: { status: 'new', type: 'other', message: 'hi' } },
    ];
    const md = renderDigest(docs, { project: 'demo-coquina', generatedAt: t('2026-11-23T12:00:00Z') });
    const at = (s) => { const i = md.indexOf(s); assert.ok(i >= 0, `missing ${s}`); return i; };
    assert.ok(at('## Status: new (4)') < at('## Status: done (1)'));
    assert.ok(at('### bug (2)') < at('### idea (1)'));
    assert.ok(at('`new-bug`') < at('`old-bug`'));
    assert.ok(at('`old-bug`') < at('`new-idea`'));
    assert.ok(at('`new-idea`') < at('`other1`'));
    assert.ok(at('`other1`') < at('`done-idea`'));
    assert.ok(md.includes('u1 / a@example.com'));
    assert.ok(md.includes('2026-11-23 10:00 UTC'));
  });

  it('a client-chosen doc id cannot break out of its code span or line', () => {
    const md = renderDigest([{ id: 'evil`\n# Heading\r\u0007x', data: { status: 'new', type: 'bug', message: 'm' } }], { project: 'demo-coquina' });
    assert.ok(md.includes('`evil# Headingx`'));
    assert.ok(!/^# Heading/m.test(md));
  });
});

const skip = firestoreEmulator() ? false : 'Firestore emulator not running (use firebase emulators:exec)';

describe('feedback-digest against the emulator', { skip }, () => {
  let app;
  let db;
  let tmp;

  before(async () => {
    const functionsDir = path.join(__dirname, '..', 'functions');
    const fromFunctions = (id) => require(require.resolve(id, { paths: [functionsDir] }));
    const { initializeApp } = fromFunctions('firebase-admin/app');
    const { getFirestore, Timestamp } = fromFunctions('firebase-admin/firestore');
    app = initializeApp({ projectId: PROJECT_ID }, `digest-test-${Date.now()}`);
    db = getFirestore(app);
    tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'cq-digest-'));
    const col = db.collection('feedback');
    for (const d of await col.listDocuments()) await d.delete();
    const base = { screen: 'Recipes', appVersion: '0.2.3 (5)', device: 'Google Pixel 8', os: 'Android 15 (API 35)' };
    await col.doc('fb-1').set({ ...base, type: 'bug', message: 'Older bug', uid: null, email: null, status: 'new', createdAt: Timestamp.fromMillis(Date.parse('2026-11-20T09:00:00Z')) });
    await col.doc('fb-2').set({ ...base, type: 'bug', message: 'Newer <b>bug</b>\n# not a heading', uid: 'u-ada', email: 'ada@example.com', status: 'new', createdAt: Timestamp.fromMillis(Date.parse('2026-11-23T09:00:00Z')) });
    await col.doc('fb-3').set({ ...base, type: 'idea', message: 'An idea', uid: null, email: null, status: 'new', createdAt: Timestamp.fromMillis(Date.parse('2026-11-22T09:00:00Z')) });
    await col.doc('fb-4').set({ ...base, type: 'other', message: 'Seen', uid: null, email: null, status: 'read', createdAt: Timestamp.fromMillis(Date.parse('2026-11-23T11:00:00Z')) });
  });

  after(async () => {
    if (db) for (const d of await db.collection('feedback').listDocuments()) await d.delete();
    if (app) await app.delete();
    if (tmp) fs.rmSync(tmp, { recursive: true, force: true });
  });

  it('reads the seeded docs and writes the grouped digest (read-only)', async () => {
    const out = path.join(tmp, 'feedback.md');
    const stdout = execFileSync(process.execPath, [SCRIPT, '--project', PROJECT_ID, '--emulator', firestoreEmulator(), '--out', out], {
      encoding: 'utf8', env: { ...process.env },
    });
    assert.match(stdout, /Read 4 feedback doc\(s\) and 0 report\(s\) from emulator/);
    assert.ok(!stdout.includes('ada@example.com'), 'stdout never prints emails');
    const md = fs.readFileSync(out, 'utf8');
    const at = (s) => { const i = md.indexOf(s); assert.ok(i >= 0, `missing ${s}\n${md}`); return i; };
    assert.ok(at('## Status: new (3)') < at('## Status: read (1)'));
    assert.ok(at('`fb-2`') < at('`fb-1`'));
    assert.ok(at('`fb-1`') < at('`fb-3`'));
    assert.ok(md.includes('&lt;b&gt;bug&lt;/b&gt;'));
    assert.ok(md.includes('  > \\# not a heading'));
    // Still exactly 4 docs, unchanged: the digest wrote nothing to Firestore.
    const snap = await db.collection('feedback').get();
    assert.equal(snap.size, 4);
    assert.equal(snap.docs.find((d) => d.id === 'fb-4').get('status'), 'read');
  });

  it('refuses a real-project run while the emulator variable is set', () => {
    let failed = false;
    try {
      execFileSync(process.execPath, [SCRIPT, '--project', 'recipe-14bb2'], { encoding: 'utf8', stdio: 'pipe', env: { ...process.env } });
    } catch (e) {
      failed = true;
      assert.match(String(e.stderr), /FIRESTORE_EMULATOR_HOST is set/);
    }
    assert.ok(failed);
  });
});
