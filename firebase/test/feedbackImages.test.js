// Feedback screenshots (2026-11-30): the pure helpers and the nightly cleanup, with a fake bucket (no emulator).
'use strict';

const { describe, it } = require('node:test');
const assert = require('node:assert/strict');
const { isExpired, feedbackIdOf, countByFeedback, deleteOldFeedbackImages, RETENTION_DAYS } = require('../functions/lib/feedbackImages');
const { deleteUserPhotos } = require('../functions/lib/deleteAccount');

const ID = 'AbCdEfGhIjKlMnOpQrSt'; // 20 characters, as a Firestore auto id
const now = new Date('2026-11-30T12:00:00Z');
const daysAgo = (d) => new Date(now.getTime() - d * 24 * 60 * 60 * 1000).toISOString();

describe('feedbackImages helpers', () => {
  it('keeps 90 days, then expires', () => {
    assert.equal(RETENTION_DAYS, 90);
    assert.equal(isExpired({ metadata: { timeCreated: daysAgo(89) } }, now), false);
    assert.equal(isExpired({ metadata: { timeCreated: daysAgo(90.01) } }, now), true);
    // No readable time: left for the next run, never deleted blind.
    assert.equal(isExpired({ metadata: {} }, now), false);
    assert.equal(isExpired({}, now), false);
  });

  it('reads the feedback id only from the exact path shape', () => {
    assert.equal(feedbackIdOf(`feedbackImages/ann/${ID}/1.jpg`), ID);
    assert.equal(feedbackIdOf(`feedbackImages/ann/${ID}/3.jpg`), ID);
    for (const bad of [`feedbackImages/ann/${ID}/4.jpg`, `feedbackImages/ann/${ID}/1.png`, `feedbackImages/ann/short/1.jpg`,
      `users/ann/${ID}/1.jpg`, `feedbackImages/${ID}/1.jpg`, '', null]) assert.equal(feedbackIdOf(bad), null);
  });

  it('counts images per feedback doc', () => {
    const other = 'ZZZZZZZZZZZZZZZZZZZZ';
    assert.deepEqual(countByFeedback([`feedbackImages/a/${ID}/1.jpg`, `feedbackImages/a/${ID}/2.jpg`, `feedbackImages/b/${other}/1.jpg`, 'x']),
      { [ID]: 2, [other]: 1 });
  });
});

describe('deleteOldFeedbackImages', () => {
  const fakeBucket = (files, { fail } = {}) => {
    const left = new Map(files.map((f) => [f.name, f]));
    return {
      left,
      async getFiles(q) {
        if (fail) throw fail;
        const all = [...left.values()].filter((f) => f.name.startsWith(q.prefix));
        return [all.map((f) => ({ ...f, delete: async () => { left.delete(f.name); } })), null];
      },
    };
  };

  it('deletes only images older than 90 days', async () => {
    const b = fakeBucket([
      { name: `feedbackImages/a/${ID}/1.jpg`, metadata: { timeCreated: daysAgo(120) } },
      { name: `feedbackImages/a/${ID}/2.jpg`, metadata: { timeCreated: daysAgo(10) } },
      { name: 'users/a/recipes/r/x.jpg', metadata: { timeCreated: daysAgo(400) } },
    ]);
    assert.deepEqual(await deleteOldFeedbackImages(b, now), { looked: 2, deleted: 1 });
    assert.deepEqual([...b.left.keys()].sort(), [`feedbackImages/a/${ID}/2.jpg`, 'users/a/recipes/r/x.jpg']);
  });

  it('no bucket, or no such bucket, is nothing to do; other failures throw', async () => {
    assert.deepEqual(await deleteOldFeedbackImages(null, now), { looked: 0, deleted: 0 });
    assert.deepEqual(await deleteOldFeedbackImages(fakeBucket([], { fail: Object.assign(new Error('x'), { code: 404 }) }), now), { looked: 0, deleted: 0 });
    await assert.rejects(deleteOldFeedbackImages(fakeBucket([], { fail: new Error('refused') }), now), /refused/);
  });

  it('deleting an account also deletes its feedback images, nobody else\'s', async () => {
    const b = fakeBucket([
      { name: 'users/a/recipes/1/x.jpg' }, { name: `feedbackImages/a/${ID}/1.jpg` },
      { name: `feedbackImages/ab/${ID}/1.jpg` }, { name: `feedbackImages/b/${ID}/1.jpg` },
    ]);
    assert.equal(await deleteUserPhotos(b, 'a'), 2);
    assert.deepEqual([...b.left.keys()].sort(), [`feedbackImages/ab/${ID}/1.jpg`, `feedbackImages/b/${ID}/1.jpg`]);
  });
});
