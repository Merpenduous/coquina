// EMULATOR ONLY: puts one signed-in test account into a family, as the callables would (familyMembers/{uid},
// families/{fid} with entitled true), plus a second member's meal wish and a shared plan entry.
//   node tools\seed-family.mjs <uid> [entitled=true|false]
const FS = 'http://127.0.0.1:8280/v1/projects/demo-coquina/databases/(default)/documents';
const H = { Authorization: 'Bearer owner', 'Content-Type': 'application/json' };
const uid = process.argv[2];
const entitled = process.argv[3] !== 'false';
if (!uid) { console.error('uid?'); process.exit(1); }
const v = (x) => x === null ? { nullValue: null } : typeof x === 'boolean' ? { booleanValue: x } : typeof x === 'number'
  ? (Number.isInteger(x) ? { integerValue: String(x) } : { doubleValue: x }) : typeof x === 'string' ? { stringValue: x }
  : Array.isArray(x) ? { arrayValue: { values: x.map(v) } } : { mapValue: { fields: Object.fromEntries(Object.entries(x).map(([k, y]) => [k, v(y)])) } };
async function put(path, obj, stamp) {
  const fields = { ...obj };
  if (stamp) fields._ts = Object.fromEntries(Object.keys(obj).map((k) => [k, stamp]));
  const r = await fetch(`${FS}/${path}`, { method: 'PATCH', headers: H, body: JSON.stringify({ fields: Object.fromEntries(Object.entries(fields).map(([k, x]) => [k, v(x)])) }) });
  if (!r.ok) throw new Error(`${path} ${r.status} ${await r.text()}`);
}
const fid = 'fam-test-1';
const other = 'otherMemberUid000000000001';
const now = Date.now();
const today = Math.floor(Date.UTC(new Date().getFullYear(), new Date().getMonth(), new Date().getDate()) / 86400000);
await put(`familyMembers/${uid}`, { familyId: fid, joinedAt: now });
await put(`families/${fid}`, { name: 'The Test Family', memberUids: [uid, other], members: { [uid]: { name: 'Me', photoUrl: null, joinedAt: now }, [other]: { name: 'Ellie', photoUrl: null, joinedAt: now + 1 } }, createdBy: uid, createdAt: now, entitled, entitledCheckedAt: now });
const snap = { title: 'Ellie\'s mac and cheese', ingredients: ['8 oz macaroni', '2 cups cheddar, grated', '1 cup milk'], steps: ['Boil the pasta.', 'Melt the cheese into the milk.', 'Stir together.'], servings: 4 };
await put(`families/${fid}/recipes/ellies-recipe-id`, { id: 'ellies-recipe-id', ...snap, sharedBy: other, sharedAt: now });
await put(`families/${fid}/recipes/ellies-taco`, { id: 'ellies-taco', title: 'Taco night', ingredients: ['1 lb ground beef', '8 tortillas'], steps: ['Brown the beef.', 'Fill the tortillas.'], sharedBy: other, sharedAt: now });
await put(`families/${fid}/mealWishes/wish-1`, { recipeId: 'ellies-recipe-id', title: snap.title, wishedBy: other, wishedByName: 'Ellie', wishedAt: now, plannedFor: null, planEntryId: null, isDeleted: false }, now);
await put(`families/${fid}/plan/fplan-1`, { epochDay: today + 1, kind: 'RECIPE', title: 'Taco night', recipeId: 'ellies-taco', servings: null, note: null, makesExtra: false, course: 'DINNER', isDeleted: false }, now);
await put(`families/${fid}/grocery/fgro-1`, { key: 'tortilla', name: 'Tortillas', amount: null, unit: null, unitText: null, category: 'BAKERY', fromRecipes: ['Taco night'], checked: false, manual: false, pantryNote: null, sources: ['plan:fplan-1'], sortOrder: 1, isDeleted: false }, now);
console.log(`Family ${fid} (entitled=${entitled}) for ${uid}`);
