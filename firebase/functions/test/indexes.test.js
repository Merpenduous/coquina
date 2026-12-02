// firestore.indexes.json (review finding RO-2): every collection-group query in the functions has its index entry in
// the file (the emulator does not enforce indexes, so the emulator tests pass either way), and the read-only drift
// tool (tools/index-drift.js) reads the CLI's output and never lets a deploy remove a live entry unnoticed.
'use strict';

const { describe, it } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const drift = require('../../tools/index-drift');

const FILE = JSON.parse(fs.readFileSync(path.join(__dirname, '..', '..', 'firestore.indexes.json'), 'utf8'));

/** Every .js file under the functions folder (not node_modules or tests). */
function sources(dir = path.join(__dirname, '..')) {
  const out = [];
  for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
    if (e.name === 'node_modules' || e.name === 'test' || e.name.startsWith('.')) continue;
    const p = path.join(dir, e.name);
    if (e.isDirectory()) out.push(...sources(p));
    else if (e.name.endsWith('.js')) out.push(p);
  }
  return out;
}

/** collectionGroup('x').where('field', ...) calls in the code: [{group, field, file}]. */
function collectionGroupQueries() {
  const re = /collectionGroup\(\s*'([^']+)'\s*\)\s*\.where\(\s*'([^']+)'/g;
  const out = [];
  for (const f of sources()) {
    const text = fs.readFileSync(f, 'utf8');
    for (const m of text.matchAll(re)) out.push({ group: m[1], field: m[2], file: path.basename(f) });
  }
  return out;
}

describe('firestore.indexes.json', () => {
  it('deleteAccount\'s three collection-group queries are found (so the check below is not vacuous)', () => {
    const q = collectionGroupQueries().filter((x) => x.file === 'deleteAccount.js').map((x) => `${x.group}.${x.field}`).sort();
    assert.deepEqual(q, ['mealTrains.organizerUid', 'recipes.ownerUid', 'slots.volunteerUid']);
  });

  it('every collection-group equality query has an ASCENDING COLLECTION_GROUP entry, keeping the COLLECTION ones', () => {
    for (const { group, field, file } of collectionGroupQueries()) {
      const o = FILE.fieldOverrides.find((x) => x.collectionGroup === group && x.fieldPath === field);
      assert.ok(o, `${file}: collectionGroup('${group}').where('${field}') has no field override in firestore.indexes.json`);
      const has = (order, scope) => o.indexes.some((e) => e.order === order && e.queryScope === scope);
      assert.ok(has('ASCENDING', 'COLLECTION_GROUP'), `${group}.${field}: needs ASCENDING COLLECTION_GROUP`);
      // An override replaces the automatic indexes, so the per-collection ones must be listed again.
      assert.ok(has('ASCENDING', 'COLLECTION') && has('DESCENDING', 'COLLECTION'), `${group}.${field}: keep the COLLECTION entries`);
    }
  });

  it('no exemption ("indexes": []) is on a field the code filters or sorts on', () => {
    const exempt = FILE.fieldOverrides.filter((o) => o.indexes.length === 0).map((o) => o.fieldPath);
    // The functions and the website (web/src, modular SDK: where('field', ...)); the phone app lives in another repo and
    // queries recipes only by _m (packages/core/src/sync/firestoreValues.ts MODIFIED_FIELD).
    const re = /(?:\.|\b)(?:where|orderBy)\(\s*'([^']+)'/g;
    const web = path.join(__dirname, '..', '..', '..', 'web', 'src');
    for (const f of [...sources(), ...(fs.existsSync(web) ? sources(web) : [])]) {
      for (const m of fs.readFileSync(f, 'utf8').matchAll(re)) {
        assert.ok(!exempt.includes(m[1]), `${path.basename(f)} queries '${m[1]}', which firestore.indexes.json exempts`);
      }
    }
  });
});

describe('tools/index-drift.js', () => {
  const cg = { collectionGroup: 'slots', fieldPath: 'volunteerUid', indexes: [
    { order: 'ASCENDING', queryScope: 'COLLECTION' }, { order: 'DESCENDING', queryScope: 'COLLECTION' },
    { order: 'ASCENDING', queryScope: 'COLLECTION_GROUP' }] };

  it('the file against itself is the same, in both CLI output shapes', () => {
    assert.equal(drift.diffIndexes(FILE, FILE).same, true);
    assert.equal(drift.diffIndexes({ status: 'success', result: FILE }, FILE).same, true);
  });

  it('reads the plain CLI output with log lines around the JSON', () => {
    const text = `i  firestore: listing\n${JSON.stringify(FILE, null, 2)}\n`;
    assert.equal(drift.diffIndexes(drift.parseLoose(text), FILE).same, true);
  });

  it('live output with the API\'s extra keys and a trailing __name__ still matches', () => {
    const live = { indexes: [{ collectionGroup: 'a', queryScope: 'COLLECTION', apiScope: 'ANY_API', density: 'SPARSE_ALL',
      fields: [{ fieldPath: 'x', order: 'ASCENDING' }, { fieldPath: 'y', order: 'DESCENDING' }, { fieldPath: '__name__', order: 'DESCENDING' }] }],
    fieldOverrides: [{ ...cg, ttl: false, indexes: cg.indexes.map((e) => ({ ...e, apiScope: 'ANY_API', density: 'SPARSE_ALL' })).reverse() }] };
    const file = { indexes: [{ collectionGroup: 'a', queryScope: 'COLLECTION',
      fields: [{ fieldPath: 'x', order: 'ASCENDING' }, { fieldPath: 'y', order: 'DESCENDING' }] }], fieldOverrides: [cg] };
    assert.equal(drift.diffIndexes(live, file).same, true);
  });

  it('never deployed: everything is only in the file, and the guard lets the deploy create it', () => {
    const d = drift.diffIndexes({ indexes: [], fieldOverrides: [] }, FILE);
    assert.equal(d.same, false);
    assert.equal(d.overridesOnlyFile.length, FILE.fieldOverrides.length);
    assert.deepEqual(d.wouldRemove, []);
  });

  it('live-only indexes and overrides are reported, and are not removals (the deploy keeps them)', () => {
    const live = { indexes: [{ collectionGroup: 'b', queryScope: 'COLLECTION', fields: [{ fieldPath: 'x', order: 'ASCENDING' }, { fieldPath: 'y', order: 'ASCENDING' }] }],
      fieldOverrides: [cg, { collectionGroup: 'ideas', fieldPath: 'text', indexes: [] }] };
    const d = drift.diffIndexes(live, { indexes: [], fieldOverrides: [cg] });
    assert.deepEqual(d.indexesOnlyLive, ['b|COLLECTION|x:ASCENDING,y:ASCENDING']);
    assert.deepEqual(d.overridesOnlyLive, ['ideas.text']);
    assert.deepEqual(d.wouldRemove, []);
  });

  it('an override the file would shrink is a removal, and --guard fails on it', () => {
    const live = { indexes: [], fieldOverrides: [{ ...cg, indexes: [...cg.indexes, { arrayConfig: 'CONTAINS', queryScope: 'COLLECTION' }] }] };
    const d = drift.diffIndexes(live, { indexes: [], fieldOverrides: [cg] });
    assert.deepEqual(d.wouldRemove, [{ override: 'slots.volunteerUid', removed: ['array-CONTAINS@COLLECTION'] }]);
    const dir = fs.mkdtempSync(path.join(require('node:os').tmpdir(), 'drift-'));
    fs.writeFileSync(path.join(dir, 'live.json'), JSON.stringify(live));
    fs.writeFileSync(path.join(dir, 'file.json'), JSON.stringify({ indexes: [], fieldOverrides: [cg] }));
    const log = console.log;
    console.log = () => {};
    try {
      assert.equal(drift.main([path.join(dir, 'live.json'), path.join(dir, 'file.json'), '--guard']), 1);
      assert.equal(drift.main([path.join(dir, 'file.json'), path.join(dir, 'file.json'), '--guard']), 0);
      assert.equal(drift.main([path.join(dir, 'live.json'), path.join(dir, 'file.json')]), 1);
    } finally {
      console.log = log;
    }
  });

  it('input that is not an index spec is exit code 2', () => {
    assert.throws(() => drift.specOf({ status: 'error' }));
    const dir = fs.mkdtempSync(path.join(require('node:os').tmpdir(), 'drift-'));
    fs.writeFileSync(path.join(dir, 'bad.json'), 'Error: permission denied');
    const err = console.error;
    console.error = () => {};
    try {
      assert.equal(drift.main([path.join(dir, 'bad.json'), path.join(dir, 'bad.json')]), 2);
    } finally {
      console.error = err;
    }
  });
});
