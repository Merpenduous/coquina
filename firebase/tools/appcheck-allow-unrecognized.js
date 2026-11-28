// Todd 2026-11-24 03:29Z: "loosen App Check for testing". One field on the Coquina release app only:
// appIntegrity.allowUnrecognizedVersion = true (or `false` as argv to tighten again).
const path = require('path');
const { GoogleAuth } = require(path.join('D:/VS_Claude/BluegrassDigital/Recipe/Claude/firebase/functions/node_modules/google-auth-library'));
const value = process.argv[2] === 'true';
(async () => {
  const c = await new GoogleAuth({ scopes: ['https://www.googleapis.com/auth/cloud-platform'] }).getClient();
  const name = 'projects/235618445593/apps/1:235618445593:android:ddd7d503f0598724aefd88/playIntegrityConfig';
  const u = 'https://firebaseappcheck.googleapis.com/v1beta/' + name;
  console.log('before', JSON.stringify((await c.request({ url: u })).data));
  await c.request({ url: u + '?updateMask=appIntegrity.allowUnrecognizedVersion', method: 'PATCH',
    data: { name, appIntegrity: { allowUnrecognizedVersion: value } } });
  console.log('after ', JSON.stringify((await c.request({ url: u })).data));
})().catch(e => { console.error('ERR', e.response ? e.response.status + ' ' + JSON.stringify(e.response.data).slice(0, 400) : e.message); process.exit(1); });
