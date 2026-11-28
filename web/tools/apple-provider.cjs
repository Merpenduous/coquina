// Shows how the Apple provider is set up in Firebase Auth for recipe-14bb2 (read-only; prints no secret).
//   with-deployer.ps1 node tools\apple-provider.cjs --project recipe-14bb2
const { GoogleAuth } = require('../../firebase/functions/node_modules/google-auth-library');

const PROJECT = 'recipe-14bb2';
if (process.argv[3] !== PROJECT) { console.error('Pass --project recipe-14bb2'); process.exit(1); }
(async () => {
  const client = await new GoogleAuth({ scopes: ['https://www.googleapis.com/auth/cloud-platform'] }).getClient();
  const url = `https://identitytoolkit.googleapis.com/admin/v2/projects/${PROJECT}/defaultSupportedIdpConfigs/apple.com`;
  const d = (await client.request({ url })).data;
  console.log(JSON.stringify({
    enabled: d.enabled,
    servicesId: d.clientId || null,
    bundleIds: d.appleSignInConfig?.bundleIds || [],
    teamId: d.appleSignInConfig?.codeFlowConfig?.teamId || null,
    keyId: d.appleSignInConfig?.codeFlowConfig?.keyId || null,
    privateKeySet: !!d.appleSignInConfig?.codeFlowConfig?.privateKey,
  }, null, 2));
})().catch((e) => { console.error('Failed:', e.response?.status, e.response?.data?.error?.message || e.message); process.exit(1); });
