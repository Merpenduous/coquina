// Todd 2026-11-24 03:54:57Z: "turn on photo backup in us-central1". recipe-14bb2 only; creates the default Firebase Storage bucket.
const path = require('path');
const { GoogleAuth } = require(path.join('D:/VS_Claude/BluegrassDigital/Recipe/Claude/firebase/functions/node_modules/google-auth-library'));
const P = 'recipe-14bb2', sleep = ms => new Promise(r => setTimeout(r, ms));
(async () => {
  const c = await new GoogleAuth({ scopes: ['https://www.googleapis.com/auth/cloud-platform'] }).getClient();
  const su = `https://serviceusage.googleapis.com/v1/projects/${P}/services/firebasestorage.googleapis.com`;
  let st = (await c.request({ url: su })).data.state;
  console.log('firebasestorage API:', st);
  if (st !== 'ENABLED') {
    await c.request({ url: su + ':enable', method: 'POST', data: {} });
    for (let i = 0; i < 20 && st !== 'ENABLED'; i++) { await sleep(5000); st = (await c.request({ url: su })).data.state; }
    console.log('after enable:', st); await sleep(15000);
  }
  const u = `https://firebasestorage.googleapis.com/v1alpha/projects/${P}/defaultBucket`;
  try { console.log('exists', JSON.stringify((await c.request({ url: u })).data)); return; }
  catch (e) { console.log('default bucket lookup:', e.response && e.response.status); if (!e.response || e.response.status !== 404) throw e; }
  console.log('created', JSON.stringify((await c.request({ url: u, method: 'POST', data: { location: 'us-central1' } })).data));
})().catch(e => { console.error('ERR', e.response ? e.response.status + ' ' + JSON.stringify(e.response.data).slice(0, 500) : e.message); process.exit(1); });
