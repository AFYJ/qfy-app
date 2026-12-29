// يرسل الإشعار عبر Firebase. لا يستدعيه إلا قاعدة البيانات بكلمة سر خاصة
const account = JSON.parse(Deno.env.get('FIREBASE_SERVICE_ACCOUNT')!);
const b64 = (data: Uint8Array | string) =>
  btoa(String.fromCharCode(...(typeof data === 'string' ? new TextEncoder().encode(data) : data))).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');

let cached = { token: '', until: 0 };
async function accessToken() {
  if (Date.now() < cached.until) return cached.token;
  const now = Math.floor(Date.now() / 1000);
  const unsigned = `${b64(JSON.stringify({ alg: 'RS256', typ: 'JWT' }))}.${b64(JSON.stringify({
    iss: account.client_email, scope: 'https://www.googleapis.com/auth/firebase.messaging',
    aud: 'https://oauth2.googleapis.com/token', iat: now, exp: now + 3600,
  }))}`;
  const der = Uint8Array.from(atob(account.private_key.replace(/-----[^-]+-----|\s/g, '')), (c) => c.charCodeAt(0));
  const key = await crypto.subtle.importKey('pkcs8', der, { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' }, false, ['sign']);
  const signature = new Uint8Array(await crypto.subtle.sign('RSASSA-PKCS1-v1_5', key, new TextEncoder().encode(unsigned)));
  const res = await fetch('https://oauth2.googleapis.com/token', {
    method: 'POST',
    body: new URLSearchParams({ grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer', assertion: `${unsigned}.${b64(signature)}` }),
  });
  if (!res.ok) throw new Error(`auth ${res.status}`);
  cached = { token: (await res.json()).access_token, until: Date.now() + 50 * 60 * 1000 };
  return cached.token;
}

Deno.serve(async (req) => {
  if (req.headers.get('x-push-secret') !== Deno.env.get('PUSH_SECRET')) return new Response('forbidden', { status: 403 });
  const { tokens = [], title, body, tag } = await req.json();
  const access = await accessToken();
  const results = await Promise.all((tokens as string[]).map((token) =>
    fetch(`https://fcm.googleapis.com/v1/projects/${account.project_id}/messages:send`, {
      method: 'POST',
      headers: { Authorization: `Bearer ${access}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({ message: { token, notification: { title, body }, android: { priority: 'HIGH', notification: { channel_id: 'qfy', tag } } } }),
    }).then((r) => r.status)));
  return Response.json({ results });
});
