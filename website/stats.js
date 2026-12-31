const el=id=>document.getElementById(id);
const tell=value=>el('result').textContent=value;
// Shared hosting can exhaust GitHub's unauthenticated request quota.
async function publicCounts(){
  const get=async url=>{
    const response=await fetch(url,{credentials:'omit',referrerPolicy:'no-referrer',signal:AbortSignal.timeout(10000)});
    if(!response.ok)throw Error();
    return response.json();
  };
  const [release,rows]=await Promise.all([
    get('/release.json'),get('https://api.github.com/repos/krishna28004/RemoteLink/releases?per_page=100')
  ]);
  const assets=rows.flatMap(row=>row.assets);
  const result={};
  for(const id of ['standard','firewall','linux']){
    const count=assets.find(a=>a.browser_download_url===release.publicDownloads[id])?.download_count;
    if(!Number.isSafeInteger(count)||count<0)throw Error();
    result[id]=count;
  }
  return result;
}
async function showStats(){
  let data={};
  try{
    const response=await fetch('/api/summary',{cache:'no-store'});
    if(response.ok)data=await response.json();
  }catch{}
  let d=data.downloads;
  if(!d)d=await publicCounts().catch(()=>null);
  el('total').textContent=d?(d.standard+d.firewall+d.linux)+' ZIP downloads':'Download count unavailable';
  if(d)el('split').textContent='Windows '+d.standard+' · Windows Network '+d.firewall+' · Linux '+d.linux;
  el('active').textContent=data.active==null?'Activity count unavailable':data.active+' active reporting keys';
  if(data.checked)el('checked').textContent='Checked '+new Date(data.checked).toLocaleString()+'. Counts refresh every five minutes.';
  el('generate').disabled=data.active==null;
}
async function post(path,body){
  const response=await fetch('/api/'+path,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(body)});
  if(!response.ok)throw Error();
  return response.json();
}
const field=el('secret');
const valid=()=>/^[a-f0-9]{64}$/.test(field.value);
el('generate').disabled=true;
el('generate').onclick=async()=>{
  if(field.value)return tell('Save the existing key and clear the field first.');
  el('generate').disabled=true;
  try{
    field.value=(await post('usage-key',{consent:true})).secret;
    tell('Key ready. Copy and save it privately before leaving this page.');
  }catch{tell('Could not generate a key. Please try again later.')}
  finally{el('generate').disabled=false}
};
el('copy').onclick=async()=>{
  if(!valid())return tell('Generate a key first.');
  try{await navigator.clipboard.writeText(field.value);tell('Key copied.')}
  catch{field.type='text';field.select();tell('Copy the selected key manually and keep it private.')}
};
el('forget').onclick=async()=>{
  if(!valid())return tell('Paste your private key first.');
  if(!confirm('Delete this activity record and invalidate its key?'))return;
  try{
    await post('forget-key',{token:field.value});
    field.value='';
    tell('Any matching record has been deleted. Turn off reporting in your app too.');
  }catch{tell('Deletion failed. Keep the key and retry later.')}
};
showStats();
