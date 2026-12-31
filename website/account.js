const el=id=>document.getElementById(id);
const tell=text=>el('message').textContent=text;
let challenge;
async function api(action, body) {
  const r=await fetch('/api/'+action, {cache:'no-store',redirect:'error',
    ...(body?{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(body)}:{})});
  if(action==='send' && r.status===503){
    const details=await r.json().catch(()=>null);
    if(details?.error==='ip_blocked') throw Error('Brevo blocked this network. Check the IP in the portal terminal and review Authorized IPs in Brevo.');
    throw Error('Email delivery is unavailable. Please try again later.');
  }
  if(action==='send' && r.status===429 && r.headers.has('Retry-After'))
    throw Error('Please wait '+r.headers.get('Retry-After')+' seconds before requesting another code.');
  if(!r.ok) throw Error(({429:'Too many requests. Please wait before trying again.',
    401:'Code invalid or expired, or session ended. Request a new code or refresh.',
    503:'Service unavailable. Try again later.'})[r.status]||'Open the RemoteLink account service to sign in.');
  return r.json();
}
function handle(id,event,fn) {
  el(id).addEventListener(event,async e=>{
    e.preventDefault();
    const b=e.submitter||e.currentTarget;
    b.disabled=true;
    try {await fn()} catch(err){tell(err.message)}
    finally {b.disabled=false}
  });
}
let pageIndex=0;
async function people(page) {
  const {rows,more}=await api('downloaders?page='+page);
  el('people').replaceChildren(...rows.map(row=>{
    const tr=document.createElement('tr');
    for(const key of ['email','zip','windows','android','total']){
      const cell=document.createElement('td');
      cell.textContent=row[key];
      tr.append(cell);
    }
    return tr;
  }));
  pageIndex=page;
  el('prev-page').hidden=page===0;
  el('next-page').hidden=!more;
}
handle('prev-page','click',()=>people(Math.max(0,pageIndex-1)));
handle('next-page','click',()=>people(pageIndex+1));
async function stats() {
  el('dashboard').hidden=true;
  const {counts,recent,versions}=await api('stats');
  el('metrics').replaceChildren();
  for(const [key,label] of Object.entries({verified:'Verified accounts',downloads:'File transfers',unique_downloads:'Distinct downloaders',active:'Active · 30 UTC days',today:'Active today · UTC'})){
    const tile=document.createElement('div'),number=document.createElement('strong');
    number.textContent=counts[key];
    tile.append(number,label);
    el('metrics').append(tile);
  }
  el('versions').textContent=versions.map(x=>x.kind+' · '+x.version+' — '+x.downloads+' transfers, '+x.accounts+' accounts').join('\n')||'No downloads yet';
  el('days').textContent=recent.map(x=>x.day+' — '+x.users).join('\n')||'No activity reported yet';
  await people(0);
  el('dashboard').hidden=false;
}
async function start(){
  const session=await api('session');
  if(!session.email){
    el('login').hidden=false;
    el('login').querySelector('button').disabled=!session.mailReady;
    tell(session.mailReady?'Sign in or create an account with a one-time email code.':'Email delivery is not configured yet. Downloads are locked.');
    return;
  }
  tell('Signed in as '+session.email);
  el('get-kit').querySelector('button').hidden=true;
  el('member').hidden=false;
  const kit=await api('kit');
  if(kit.available===false){
    el('kit-warning').textContent='Owner preview. Downloads are disabled.';
    if(session.admin)await stats();
    return;
  }
  if(kit.version.startsWith('RC')) el('kit-warning').textContent='Private test only. Windows is unsigned and Android is debug-signed. Stop if installation is blocked.';
  el('get-kit').querySelector('button').textContent='Download ZIP · '+kit.version;
  const id=new URLSearchParams(location.search).get('kit');
  if(id){
    const label={standard:'Windows x64',linux:'Linux LAN v1 test',firewall:'Windows Network'};
    const form=el('get-kit');
    form.querySelector('button').hidden=true;
    el('kit-warning').textContent='Requested kit unavailable.';
    if(!Object.hasOwn(label,id)||!kit.variants?.[id])return;
    if(session.admin)await stats();
    form.action='/api/download/'+id;
    form.querySelector('button').textContent='Download '+label[id]+' ZIP';
    form.querySelector('button').hidden=false;
    el('kit-warning').textContent='New Android installs only. '+(id==='linux'?'Experimental Linux LAN receiver. No video or remote WebRTC. ':'Windows installer unsigned. ')+'Stop if installation is blocked.';
    const hash=document.createElement('code');
    hash.textContent=' SHA-256 '+kit.variants[id].sha256.match(/.{8}/g).join(' ');
    el('kit-warning').append(hash);
    return;
  }
  el('get-kit').querySelector('button').hidden=false;
  const {windows,android}=await api('updates');
  if(windows&&android){
    el('windows-file').textContent='Windows installer · '+windows.version;
    el('android-file').textContent='Android APK · build '+android.build;
    el('digests').textContent='Windows SHA-256 '+windows.sha256+' · Android SHA-256 '+android.sha256;
    el('updates').hidden=false;
    const target=new URLSearchParams(location.search).get('update');
    if(['windows','android'].includes(target))el(target+'-file').focus();
  }
  if(session.admin)await stats();
}
handle('login','submit',async()=>{
  tell('Requesting your code…');
  const email=el('login').elements.email.value.trim();
  challenge=(await api('send',{email})).id;
  el('login').hidden=true;
  el('verify').hidden=false;
  tell('Check '+email+'. Your code expires in five minutes. Wait one minute before resending.');
  el('verify').elements.code.focus();
});
handle('again','click',()=>location.reload());
handle('verify','submit',async()=>{
  await api('verify',{id:challenge,code:el('verify').elements.code.value});
  location.replace('account.html'+location.search);
});
handle('logout','click',async()=>{await api('logout',{});location.replace('download.html')});
handle('refresh','click',stats);
handle('delete','click',async()=>{
  if(!confirm('Delete your account, download history and usage reports? This cannot be undone. PC pairing is unaffected.'))return;
  await api('delete',{confirm:true});
  location.replace('download.html');
});
handle('link','click',async()=>{
  el('secret').value=(await api('link',{})).secret;
  el('key-label').hidden=false;
  el('secret').select();
});
handle('unlink','click',async()=>{
  await api('unlink',{});
  el('secret').value='';
  el('key-label').hidden=true;
  tell('Reporting key revoked.');
});
addEventListener('pageshow',e=>{if(e.persisted)location.reload()});
start().catch(e=>tell(e.message));
