// Verifies a Firebase Auth ID token in the Worker (RS256, Google's securetoken keys), so /api/* only serves people
// signed in to Coquina. https://firebase.google.com/docs/auth/admin/verify-id-tokens#verify_id_tokens_using_a_third-party_jwt_library
const JWKS = 'https://www.googleapis.com/service_accounts/v1/jwk/securetoken@system.gserviceaccount.com';
let cache = { at: 0, keys: null };

function b64url(s) {
  const b = atob(s.replace(/-/g, '+').replace(/_/g, '/').padEnd(Math.ceil(s.length / 4) * 4, '='));
  return Uint8Array.from(b, (c) => c.charCodeAt(0));
}

async function keys() {
  if (cache.keys && Date.now() - cache.at < 3600_000) return cache.keys;
  const res = await fetch(JWKS, { cf: { cacheTtl: 3600 } });
  if (!res.ok) throw new Error('keys');
  cache = { at: Date.now(), keys: (await res.json()).keys || [] };
  return cache.keys;
}

/** The token's uid, or null when it is missing, forged, expired or for another project. */
export async function verifyIdToken(token, projectId, now = Date.now() / 1000) {
  try {
    const [h, p, s] = String(token || '').split('.');
    if (!h || !p || !s) return null;
    const header = JSON.parse(new TextDecoder().decode(b64url(h)));
    const payload = JSON.parse(new TextDecoder().decode(b64url(p)));
    if (header.alg !== 'RS256') return null;
    if (payload.aud !== projectId || payload.iss !== `https://securetoken.google.com/${projectId}`) return null;
    if (!(payload.exp > now) || !(payload.iat <= now + 300) || !payload.sub) return null;
    const jwk = (await keys()).find((k) => k.kid === header.kid);
    if (!jwk) return null;
    const key = await crypto.subtle.importKey('jwk', jwk, { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' }, false, ['verify']);
    const ok = await crypto.subtle.verify('RSASSA-PKCS1-v1_5', key, b64url(s), new TextEncoder().encode(`${h}.${p}`));
    return ok ? payload.sub : null;
  } catch {
    return null;
  }
}
