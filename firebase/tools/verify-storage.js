// Read-only: live storage rules vs local, bucket location/access/soft delete, IAM public check, functions SA rights; plus unauthenticated probe.
const path = require('path'), fs = require('fs');
const { GoogleAuth } = require(path.join('D:/VS_Claude/BluegrassDigital/Recipe/Claude/firebase/functions/node_modules/google-auth-library'));
const B = 'recipe-14bb2.firebasestorage.app';
(async () => {
  const c = await new GoogleAuth({ scopes: ['https://www.googleapis.com/auth/cloud-platform'] }).getClient();
  try {
    const rel = await c.request({ url: 'https://firebaserules.googleapis.com/v1/projects/recipe-14bb2/releases/' + 'firebase.storage/' + B });
    const rs = await c.request({ url: 'https://firebaserules.googleapis.com/v1/' + rel.data.rulesetName });
    console.log('rules', rel.data.updateTime, 'identical:', rs.data.source.files[0].content === fs.readFileSync('D:/VS_Claude/BluegrassDigital/Recipe/Claude/firebase/storage.rules', 'utf8'));
  } catch (e) { console.log('rules ERR', e.response ? e.response.status : e.message); }
  try {
    const b = (await c.request({ url: 'https://storage.googleapis.com/storage/v1/b/' + B })).data;
    console.log('bucket', b.location, JSON.stringify(b.iamConfiguration), 'softDelete', JSON.stringify(b.softDeletePolicy), 'versioning', JSON.stringify(b.versioning));
  } catch (e) { console.log('bucket ERR', e.response ? e.response.status : e.message); }
  try {
    const p = (await c.request({ url: `https://storage.googleapis.com/storage/v1/b/${B}/iam` })).data;
    for (const x of p.bindings) console.log('iam', x.role, x.members.join(','));
  } catch (e) { console.log('iam ERR', e.response ? e.response.status : e.message); }
  const r1 = await fetch(`https://firebasestorage.googleapis.com/v0/b/${B}/o`); console.log('anon list', r1.status);
  const r2 = await fetch(`https://firebasestorage.googleapis.com/v0/b/${B}/o?name=users%2Fx%2Frecipes%2Fy%2F0123456789abcdef0123456789abcdef.jpg`, { method: 'POST', headers: { 'Content-Type': 'image/jpeg' }, body: 'x' }); console.log('anon upload', r2.status);
})();
