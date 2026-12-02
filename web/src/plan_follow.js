// Plan entries follow a recipe moved into a box (Todd, 2026-12-02: "meal plan after a move - plan entries moved to
// family box should point at family box"), the website's twin of the app's core plan/planFollow.ts. A recipe moved from
// My box into the family box or a Friend Group's leaves My box; the plan entries that used it now name its id in the
// box, as the app's do. It happens where the move lands in this browser: straight away (views/box.js send), or, for a
// family member's move that waits for the owner, when this browser sees it approved (views/family_box.js
// settleImports). The pure half is here (node-tested); followMoves / followCopies do the writes.
//
// Which plans (as the app):
//   - the person's own plan, wherever it is: on screen, or in users/{uid}/plan while the family's plan is on screen;
//   - the family's shared plan, only for a move into THAT family's box; the moved recipe then goes up as the family's
//     snapshot under its box id, so every member (older apps too) still opens it from the plan. A Friend Group move
//     leaves the family's plan alone: the rest of the family can't open that box, and the old snapshot still serves.
// Copy all on leaving a box: the person's own plan names the copies in My box (they can't open that box any more).

/**
 * Pure: the writes that point plan [entries] (Map or iterable of {id, recipeId, isDeleted?}) on a moved recipe at its
 * new id. [moves]: [[fromId, toId]].
 * @returns {{id: string, recipeId: string}[]}
 */
export function planRepoints(entries, moves) {
  const to = new Map((moves || []).filter(([a, b]) => a && b && a !== b));
  const out = [];
  for (const e of entries instanceof Map ? entries.values() : entries || []) {
    if (!e || e.isDeleted === true || typeof e.recipeId !== 'string') continue;
    const next = to.get(e.recipeId);
    if (next) out.push({ id: e.id, recipeId: next });
  }
  return out;
}

/**
 * Pure: which plans follow. [space]: where the plan on screen lives ('users/{uid}' or 'families/{fid}'); [boxFamilyId]:
 * the box the recipe moved into (null for Copy all, which is the person's own plan only).
 * @returns {{onScreen: boolean, ownElsewhere: boolean, snapshotIn: string|null}} onScreen: the plan on screen follows;
 *   ownElsewhere: the person's own plan, not on screen, follows; snapshotIn: the family whose snapshot goes up.
 */
export function followTargets({ space, uid, boxFamilyId = null }) {
  if (!space || space === `users/${uid}`) return { onScreen: true, ownElsewhere: false, snapshotIn: null };
  const fid = space.startsWith('families/') ? space.slice('families/'.length) : null;
  const shared = !!fid && boxFamilyId === fid;
  return { onScreen: shared, ownElsewhere: true, snapshotIn: shared ? fid : null };
}

/**
 * The writes, for [moves] ([[ownId, boxId]]) into box [boxFamilyId]. Call before the own copies are deleted (the
 * snapshot is made from them). [io]: {space, uid, plan (the plan on screen, Map id -> entry), recipes (Map id ->
 * recipe), pushFields, ownPlanIdsOn, shareSnapshot(fid, recipe, id)}. Best effort: a failed write leaves that entry on
 * the old id, as before. Returns how many entries were pointed at the box.
 */
export async function followMoves(moves, boxFamilyId, io) {
  const pairs = (moves || []).filter(([a, b]) => a && b && a !== b);
  if (!pairs.length || !io.uid) return 0;
  const t = followTargets({ space: io.space, uid: io.uid, boxFamilyId });
  let n = 0;
  if (t.onScreen) {
    const writes = planRepoints(io.plan, pairs);
    n += await writeAll(writes, (w) => io.pushFields(io.space, 'plan', w.id, { recipeId: w.recipeId }));
    if (t.snapshotIn) {
      const used = new Set(writes.map((w) => w.recipeId));
      for (const [ownId, boxId] of pairs) {
        const r = io.recipes.get(ownId);
        if (r && used.has(boxId)) await io.shareSnapshot(t.snapshotIn, r, boxId).catch(() => {});
      }
    }
  }
  if (t.ownElsewhere) n += await followOwnElsewhere(pairs, io);
  return n;
}

/** Copy all on leaving a box: [copies] ([[boxId, copyId]]) in the person's own plan only. */
export async function followCopies(copies, io) {
  const pairs = (copies || []).filter(([a, b]) => a && b && a !== b);
  if (!pairs.length || !io.uid) return 0;
  const t = followTargets({ space: io.space, uid: io.uid });
  if (t.onScreen) return writeAll(planRepoints(io.plan, pairs), (w) => io.pushFields(io.space, 'plan', w.id, { recipeId: w.recipeId }));
  return followOwnElsewhere(pairs, io);
}

async function followOwnElsewhere(pairs, io) {
  let n = 0;
  for (const [from, to] of pairs) {
    const ids = await io.ownPlanIdsOn(io.uid, from).catch(() => []);
    n += await writeAll(ids.map((id) => ({ id, recipeId: to })), (w) => io.pushFields(`users/${io.uid}`, 'plan', w.id, { recipeId: w.recipeId }));
  }
  return n;
}

async function writeAll(writes, write) {
  let n = 0;
  for (const w of writes) {
    try {
      await write(w);
      n++;
    } catch {
      // that entry keeps the old id
    }
  }
  return n;
}
