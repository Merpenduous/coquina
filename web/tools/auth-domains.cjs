// Lists, or adds one domain to, Firebase Auth's authorized domains for recipe-14bb2 (Identity Toolkit admin API).
// Run through ..\firebase\tools\with-deployer.ps1 so it authenticates as the coquina-deployer service account:
//   with-deployer.ps1 node tools\auth-domains.cjs --project recipe-14bb2            (list)
//   with-deployer.ps1 node tools\auth-domains.cjs --project recipe-14bb2 --add coquina.classical.coffee
// Adding keeps every existing domain (GET first, PATCH the whole list); it never removes one.
const { GoogleAuth } = require('../../firebase/functions/node_modules/google-auth-library');

const PROJECT = 'recipe-14bb2';
const args = process.argv.slice(2);
const pi = args.indexOf('--project');
if (pi < 0 || args[pi + 1] !== PROJECT) { console.error('Pass --project recipe-14bb2'); process.exit(1); }
const ai = args.indexOf('--add');
const add = ai >= 0 ? args[ai + 1] : null;
if (add && !/^[a-z0-9.-]+\.[a-z]{2,}$/.test(add)) { console.error('Not a domain'); process.exit(1); }

(async () => {
  const auth = new GoogleAuth({ scopes: ['https://www.googleapis.com/auth/cloud-platform'] });
  const client = await auth.getClient();
  const url = `https://identitytoolkit.googleapis.com/admin/v2/projects/${PROJECT}/config`;
  const cur = (await client.request({ url })).data.authorizedDomains || [];
  console.log('Authorized domains now:', cur.join(', '));
  if (!add) return;
  if (cur.includes(add)) { console.log(`${add} is already there.`); return; }
  const next = [...cur, add];
  const res = await client.request({
    url: `${url}?updateMask=authorizedDomains`, method: 'PATCH', data: { authorizedDomains: next },
  });
  console.log('Authorized domains after:', (res.data.authorizedDomains || []).join(', '));
})().catch((e) => { console.error('Failed:', e.response?.status, e.response?.data?.error?.message || e.message); process.exit(1); });
