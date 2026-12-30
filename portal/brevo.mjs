import {isIP} from 'node:net';

export class BrevoError extends Error {
  constructor(reason, status, ip) {
    super(reason);
    this.status = status;
    this.ip = ip;
  }
}

export async function submit(env, payload, request = fetch) {
  if (!env.BREVO_API_KEY || !env.PORTAL_SENDER) throw new BrevoError('missing_configuration');
  let result;
  try {
    result = await request('https://api.brevo.com/v3/smtp/email', {
      method:'POST', redirect:'error', signal:AbortSignal.timeout(12000),
      headers:{'api-key':env.BREVO_API_KEY, 'Content-Type':'application/json'},
      body:JSON.stringify({...payload, sender:{email:env.PORTAL_SENDER,name:'RemoteLink'}})
    });
  } catch { throw new BrevoError('network_failure'); }
  if (result.status === 201) {
    await result.body?.cancel().catch(()=>{});
    return;
  }
  const info = await result.json().catch(()=>null);
  const status = result.status;
  const match = /unrecogni[sz]ed IP address\s+([a-f0-9:.]+)/i.exec(info?.message);
  if (status === 401 && match) {
    const address = match[1].replace(/\.$/,'');
    throw new BrevoError('ip_blocked', status, isIP(address) ? address : undefined);
  }
  throw new BrevoError(({401:'authentication_failed',403:'access_denied',429:'provider_limit'})[status] || 'provider_rejected', status);
}

export function sendCode(env, email, code) {
  return submit(env, {to:[{email}],subject:'Your RemoteLink verification code',
    textContent:'Your RemoteLink code is '+code+'. It expires in five minutes. Never share this code. If you did not request it, ignore this message.'});
}

// Only direct CLI invocation can select sandbox mode, never an HTTP request.
if (import.meta.main) {
  try {
    await submit(process.env, {headers:{'X-Sib-Sandbox':'drop'},to:[{email:'recipient@example.com'}],
      subject:'RemoteLink sandbox check',textContent:'Validation only.'});
    console.log('Brevo accepted the sandbox request. No email was sent.');
  } catch (error) {
    console.error(new Date().toISOString(), error instanceof BrevoError ? error.message : 'check_failed',
      error.status ?? '', error.ip ?? '');
    if (error.message === 'ip_blocked') console.error('Review this trusted network at https://app.brevo.com/security/authorised_ips');
    process.exitCode = 1;
  }
}
