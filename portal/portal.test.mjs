import test from 'node:test';
import assert from 'node:assert/strict';
import {randomInt,createHash} from 'node:crypto';
import {once} from 'node:events';
import {readFile} from 'node:fs/promises';
import {join} from 'node:path';
import {portal,kit} from './server.mjs';
import {store} from './store.mjs';

test('account, download and reporting lifecycle with simulated delivery',async t=>{
  const db=await store(':memory:');
  const port=randomInt(30000,49000), origin='http://127.0.0.1:'+port;
  const fixture=join(import.meta.dirname,'package.json');
  const bytes=await readFile(fixture);
  await assert.rejects(kit(fixture,'invalid','fixture.zip','1'));
  const file=await kit(fixture,createHash('sha256').update(bytes).digest('hex'),'fixture.zip','1');
  let clock=Date.now(), code;
  const owner='owner@example.org', email='test@example.org';
  const server=portal({...db,origin,owner,file,now:()=>clock,send:async(to,value)=>{code=value}});
  server.listen(port,'127.0.0.1');
  await once(server,'listening');
  t.after(async()=>{server.close(); await db.close()});
  const call=(path,body,cookie='',source=origin)=>fetch(origin+'/api/'+path,{
    method:body?'POST':'GET',headers:{cookie,...(source?{origin:source}:{}),
      'Content-Type':typeof body==='string'?'application/x-www-form-urlencoded':'application/json; charset=utf-8'},
    body:!body?undefined:typeof body==='string'?body:JSON.stringify(body)});
  const check=async(promise,status)=>{const r=await promise;assert.equal(r.status,status);return r};
  const request=async email=>(await (await check(call('send',{email}),200)).json()).id;
  const signIn=async email=>{
    const id=await request(email);
    const response=await check(call('verify',{id,code}),200);
    await check(call('verify',{id,code}),401);
    const value=response.headers.get('set-cookie');
    assert.match(value,/HttpOnly; SameSite=Strict/);
    return value.split(';')[0];
  };
  await check(fetch(origin+'/'),200);
  const homeRedirect=await check(fetch(origin+'/index.html?ref=test',{redirect:'manual'}),308);
  assert.equal(homeRedirect.headers.get('location'),'/?ref=test');
  await check(fetch(origin+'/private/kit.json'),404);
  await check(fetch(origin+'/local-preview/kit.json'),404);
  await check(call('download','download=zip'),401);
  await check(call('send',{email},'','https://other.example'),403);
  const id=await request(email);
  await check(call('send',{email}),429);
  for(let i=0;i<5;i++)await check(call('verify',{id,code:'000000'}),401);
  await check(call('verify',{id,code}),401);
  clock+=61000;
  const expired=await request(email);
  clock+=301000;
  await check(call('verify',{id:expired,code}),401);
  const user=await signIn(email);
  await check(call('stats',null,user),403);
  await check(call('downloaders',null,user),403);
  for (const kind of ['windows','android']) await check(call('download/'+kind,'download=1'),401);
  await check(call('download','download=zip',user,'https://other.example'),403);
  const admin=await signIn(owner);
  const stats=async()=> (await (await check(call('stats',null,admin),200)).json()).counts;
  assert.deepEqual(await stats(),{verified:2,downloads:0,unique_downloads:0,active:0,today:0});
  for(let i=0;i<2;i++){
    const r=await check(call('download','download=zip',user),200);
    assert.deepEqual(Buffer.from(await r.arrayBuffer()),bytes);
  }
  for(const offset of [-30,1]){
    await db.query('INSERT INTO rl_activity(account,day) SELECT id,? FROM rl_accounts WHERE email=?',new Date(clock+offset*86400000).toISOString().slice(0,10),email);
  }
  const outside=await (await call('stats',null,admin)).json();
  assert.equal(outside.counts.active,0);
  assert.deepEqual(outside.recent,[]);
  const token=(await (await call('link',{},user)).json()).secret;
  for(let i=0;i<2;i++)await check(call('activity',{token},'',null),200);
  await check(call('unlink',{},user),200);
  await check(call('activity',{token}),401);
  await check(call('logout',{},user),200);
  await check(call('download',{},user),401);
  clock+=61000;
  const again=await signIn(email.toUpperCase());
  assert.deepEqual(await stats(),{verified:2,downloads:2,unique_downloads:1,active:1,today:1});
  const list=await (await call('downloaders',null,admin)).json();
  assert.equal(list.rows.length,2);
  assert.deepEqual(list.rows.find(row=>row.email===email),{email,total:2,zip:2,windows:0,android:0});
  await check(call('delete',{},again),400);
  await check(call('delete',{confirm:true},again),200);
  await check(call('download',{},again),401);
  assert.deepEqual(await stats(),{verified:1,downloads:0,unique_downloads:0,active:0,today:0});
  clock+=1800000;
  await check(call('stats',null,admin),401);
});

test('Brevo IP block is actionable locally, rejects login and permits retry after authorization',async t=>{
  const {submit}=await import('./brevo.mjs');
  const origin='http://127.0.0.1:'+randomInt(30000,49000);
  let blocked=true, attempts=0;
  const send=()=>submit({BREVO_API_KEY:'test',PORTAL_SENDER:'test@example.org'}, {},async()=>{
    attempts++;
    return blocked ? Response.json({message:'We have detected you are using an unrecognised IP address 192.0.2.1. If you performed this action ...'},{status:401}) : Response.json({messageId:'test'},{status:201});
  });
  const server=portal({origin,send});
  server.listen(Number(new URL(origin).port),'127.0.0.1');
  await once(server,'listening');
  t.after(()=>server.close());
  const request=()=>fetch(origin+'/api/send',{method:'POST',headers:{origin,'Content-Type':'application/json'},body:JSON.stringify({email:'test@example.org'})});
  const failure=await request();
  assert.equal(failure.status,503);
  assert.deepEqual(await failure.json(),{error:'ip_blocked'});
  assert.equal(failure.headers.has('set-cookie'),false);
  blocked=false;
  assert.equal((await request()).status,200);
  const limited=await request();
  assert.equal(limited.status,429);
  assert.ok(Number(limited.headers.get('Retry-After'))>0);
  assert.equal(attempts,2);
});

test('owner preview blocks other addresses and every download',async t=>{
  const port=randomInt(30000,49000),origin='http://127.0.0.1:'+port;
  const owner='owner@example.org';
  let sent=0;
  const server=portal({preview:true,origin,owner,send:async()=>{sent++}});
  server.listen(port,'127.0.0.1');
  await once(server,'listening');
  t.after(()=>server.close());
  const post=(path,email)=>fetch(origin+'/api/'+path,{method:'POST',headers:{origin,'Content-Type':'application/json'},body:JSON.stringify({email})});
  assert.equal((await post('send','someone@example.org')).status,403);
  assert.equal(sent,0);
  assert.equal((await post('send',owner)).status,200);
  assert.equal(sent,1);
  for(const path of ['download','download/android','download/windows','download/standard'])assert.equal((await post(path,owner)).status,404);
  assert.deepEqual(await (await fetch(origin+'/api/kit')).json(),{available:false});
});

test('tester kits require OTP and count only verified transfers',async t=>{
  const {cachedKit}=await import('./kits.mjs');
  const {mkdtemp,rm}=await import('node:fs/promises');
  const {tmpdir}=await import('node:os');
  const dir=await mkdtemp(join(tmpdir(),'rl-kits-test-'));
  const db=await store(':memory:');
  const port=randomInt(30000,49000),origin='http://127.0.0.1:'+port;
  let code,requests=0;
  const variants={};
  for(const id of ['standard','firewall','linux']){
    variants[id]=cachedKit('fixture',{filename:id+'.zip',bytes:id.length,version:'v1',sha256:createHash('sha256').update(id).digest('hex')},
      join(dir,id),async()=>new Response(++requests===1?id.toUpperCase():id));
  }
  const server=portal({...db,origin,owner:'owner@example.org',testers:true,variants,file:variants.standard,send:async(_,c)=>{code=c}});
  server.listen(port,'127.0.0.1');
  await once(server,'listening');
  t.after(async()=>{server.close();await db.close();await rm(dir,{recursive:true,force:true})});
  const release=await (await fetch(origin+'/release.json')).json();
  assert.notEqual(release.requireLogin,true);
  assert.deepEqual(Object.keys(release.publicDownloads).sort(),['firewall','linux','standard']);
  const summary=await (await fetch(origin+'/api/summary')).json();
  assert.equal(summary.active,0);
  assert.deepEqual(Object.keys(summary).sort(),['active','checked','downloads']);
  let cookie='';
  const post=(endpoint,data={})=>fetch(origin+'/api/'+endpoint,{method:'POST',headers:{cookie,origin,'content-type':'application/json'},body:JSON.stringify(data)});
  for(const id of ['standard','linux','firewall'])assert.equal((await post('download/'+id)).status,401);
  assert.equal(requests,0);
  const {id}=await (await post('send',{email:'tester@example.org'})).json();
  cookie=(await post('verify',{id,code})).headers.get('set-cookie').split(';')[0];
  assert.equal((await post('download/linux')).status,503);
  for(const kind of ['standard','linux','firewall','linux']){
    const response=await post('download/'+kind);
    assert.equal(response.status,200);
    assert.equal(await response.text(),kind);
  }
  assert.equal(requests,4);
  // The client can receive the last byte before the server completes its insert.
  const deadline=Date.now()+2000;
  while((await db.query('SELECT id FROM rl_downloads')).length<4 && Date.now()<deadline)
    await new Promise(resolve=>setTimeout(resolve,10));
  assert.deepEqual((await db.query('SELECT kind FROM rl_downloads ORDER BY kind')).map(r=>r.kind),['firewall','linux','linux','standard']);
});

test('optional keys count only reported use, expire and can be erased without creating accounts',async t=>{
  const {summary,zipCounts}=await import('./summary.mjs');
  const db=await store(':memory:');
  const port=randomInt(30000,49000),origin='http://127.0.0.1:'+port;
  let time=Date.now();
  const server=portal({...db,origin,preview:true,now:()=>time});
  server.listen(port,'127.0.0.1');
  await once(server,'listening');
  t.after(async()=>{server.close();await db.close()});
  const post=(path,data,source=origin)=>fetch(origin+'/api/'+path,{method:'POST',headers:{...(source?{origin:source}:{}),'content-type':'application/json'},body:JSON.stringify(data)});
  const urls={standard:'a',linux:'b',firewall:'c'};
  let hits=0;
  const load=()=>zipCounts(urls,async()=>{
    hits++;
    return Response.json([{assets:['a','b','c','d'].map((url,i)=>({browser_download_url:url,download_count:i+1}))}]);
  });
  const stats=summary(db.query,()=>time,load);
  assert.equal((await post('usage-key',{})).status,400);
  assert.equal((await post('usage-key',{consent:true},null)).status,403);
  const key=async()=> (await (await post('usage-key',{consent:true})).json()).secret;
  const token=await key();
  assert.deepEqual(await stats(),{downloads:{standard:1,linux:2,firewall:3},active:0,checked:time});
  await stats();
  assert.equal(hits,1);
  for(let i=0;i<2;i++)assert.equal((await post('activity',{token},null)).status,200);
  time+=301000;
  // Desktop keys must never double-count a phone.
  assert.equal((await stats()).active,0);
  for(let i=0;i<3;i++)assert.equal((await post('app-use',{token},null)).status,200);
  assert.equal((await post('app-use',{token:'bad'},null)).status,401);
  assert.equal((await post('app-use',{token},'https://other.example')).status,403);
  time+=301000;
  assert.equal((await stats()).active,1);
  time+=86400000;
  await post('app-use',{token},null);
  assert.equal((await stats()).active,1);
  const second='b'.repeat(64);
  await post('app-use',{token:second},null);
  time+=301000;
  assert.equal((await stats()).active,2);
  await post('forget-key',{token:second},null);
  time+=301000;
  assert.equal((await stats()).active,1);
  assert.notEqual((await db.query('SELECT digest FROM rl_app_usage'))[0].digest,token);
  assert.equal((await db.query('SELECT id FROM rl_accounts')).length,0);
  assert.equal((await post('forget-key',{token})).status,200);
  assert.equal((await post('activity',{token},null)).status,401);
  await post('app-use',{token},null);
  const other=await key();
  await post('activity',{token:other},null);
  time+=31*86400000;
  assert.equal((await stats()).active,0);
  time+=60*86400000;
  assert.equal((await post('activity',{token:other},null)).status,401);
  await stats();
  assert.equal((await db.query('SELECT digest FROM rl_app_usage')).length,0);
  assert.equal((await db.query('SELECT digest FROM rl_opt_in')).length,0);
  assert.equal((await fetch(origin+'/api/stats')).status,401);
});

test('preview announces only a matching published APK and rechecks after cache expiry',async()=>{
  const {updateLookup}=await import('./public-update.mjs');
  const {android}=JSON.parse(await readFile(join(import.meta.dirname,'../website/release.json'),'utf8'));
  const {version,build,bytes,sha256}=android;
  const tag_name='android-'+build+'-test';
  const url='https://github.com/krishna28004/RemoteLink/releases/download/'+tag_name+'/RemoteLink-'+build+'-universal-release.apk';
  const asset={browser_download_url:url,state:'uploaded',digest:'sha256:'+sha256,size:bytes};
  let count=0,time=0;
  const lookup=updateLookup(async()=>Response.json({tag_name,assets:++count===1?[asset]:[]}),()=>time);
  assert.deepEqual(await lookup(),{android:{version,build,bytes,sha256,url}});
  await lookup();
  assert.equal(count,1);
  time+=300001;
  assert.deepEqual(await lookup(),{});
  for(const change of [{draft:true},{tag_name:'other'},...[{size:0},{digest:'invalid'},{state:'open'},{browser_download_url:'https://example.org'}].map(a=>({assets:[{...asset,...a}]}))]){
    assert.deepEqual(await updateLookup(async()=>Response.json({tag_name,assets:[asset],...change}))(),{});
  }
  assert.deepEqual(await updateLookup(async()=>{throw Error('offline')})(),{});
});

test('busy activity endpoint leaves login available',async t=>{
  const port=randomInt(30000,49000),origin='http://127.0.0.1:'+port,owner='owner@example.org';
  const server=portal({origin,preview:true,owner,now:()=>1,send:async()=>{}});
  server.listen(port,'127.0.0.1');
  await once(server,'listening');
  t.after(()=>server.close());
  const post=path=>fetch(origin+'/api/'+path,{method:'POST',headers:{origin,'Content-Type':'application/json'},body:JSON.stringify({email:owner})});
  for(let i=0;i<120;i++)await (await post('app-use')).text();
  assert.equal((await post('app-use')).status,429);
  assert.equal((await post('send')).status,200);
});

test('portal Docker allowlist covers the complete local runtime import tree',async()=>{
  const source=name=>readFile(join(import.meta.dirname,name),'utf8');
  const docker=await source('Dockerfile');
  const rules=(await source('Dockerfile.dockerignore')).split(/\r?\n/);
  const files=new Set(['server.mjs','package.json','package-lock.json']);
  for(const name of files){
    assert.ok(docker.split(/\s+/).includes('portal/'+name),name+' missing in Dockerfile');
    assert.ok(rules.indexOf('!portal/'+name)>rules.indexOf('portal/*'),name+' excluded from build');
    if(name.endsWith('.mjs')){
      for(const [,dependency] of (await source(name)).matchAll(/from\s*['"]\.\/([^'"]+\.mjs)['"]/g))files.add(dependency);
    }
  }
  assert.ok(rules.includes('!website/release.json'));
  assert.ok(!rules.some(rule=>rule.startsWith('!portal/') && rule!=='!portal/' && !files.has(rule.slice(8))));
});
