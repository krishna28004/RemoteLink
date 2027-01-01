import {summary} from './summary.mjs';
import {publicUpdate} from './public-update.mjs';
import {testerKits} from './kits.mjs';
import {sendCode,BrevoError} from './brevo.mjs';
import { createServer } from 'node:http';
import { randomBytes, randomInt, createHash, timingSafeEqual } from 'node:crypto';
import { createReadStream, existsSync } from 'node:fs';
import { readFile,stat } from 'node:fs/promises';
import { pipeline } from 'node:stream/promises';
import { join,extname,resolve } from 'node:path';
import { loadUpdates } from './updates.mjs';
import { store } from './store.mjs';

const token = () => randomBytes(32).toString('hex');
const hash = s => createHash('sha256').update(s).digest('hex');
const day = t => new Date(t).toISOString().slice(0,10);
const types = {'.html':'text/html; charset=utf-8','.js':'text/javascript','.css':'text/css','.svg':'image/svg+xml','.webp':'image/webp','.png':'image/png','.json':'application/json'};
const minute = 60000;
const site = resolve(import.meta.dirname,'../website');
const pages = /^\/(?:[a-z-]+\.(?:html|js|css)|release\.json|assets\/[\w-]+\.(?:svg|webp|png))$/;

export async function kit(path, digest, filename, version) {
  const h=createHash('sha256');
  for await (const chunk of createReadStream(path)) h.update(chunk);
  if (!/^[a-zA-Z0-9.-]+\.zip$/.test(filename) || h.digest('hex')!==digest) throw Error('Invalid ZIP or SHA-256');
  return {path,sha256:digest,filename,version,bytes:(await stat(path)).size};
}

export async function loadVariants(folder,version){
  const path=join(folder,'variants.json');
  if(!existsSync(path))return {};
  const manifest=JSON.parse(await readFile(path,'utf8'));
  if(manifest.base!==version)return {};
  const variants={};
  for(const id of ['standard','linux','firewall']){
    const name='RemoteLink-'+version+'-'+id+'.zip';
    variants[id]=await kit(join(folder,name),manifest[id],name,version);
  }
  return variants;
}

export function portal({query, origin, owner, send, file, getUpdate=publicUpdate, testers=false, preview=false, variants={}, updates={}, now=Date.now, daily=250}) {
  const publicSummary=summary(query,now);
  const pending=new Set();
  const sessions=new Map(), codes=new Map(), limits=new Map();
  const secure=origin.startsWith('https:');
  const cookie=secure?'__Host-rl':'rl_local';
  function allow(key,max,period) {
    let hit=limits.get(key);
    if (!hit || hit.until<=now()) limits.set(key,hit={count:0,until:now()+period});
    return ++hit.count<=max;
  }
  const sweep=setInterval(()=>{
    for (const cache of [sessions,codes,limits])
      for (const [key,value] of cache) if(value.until<=now()) cache.delete(key);
  },minute).unref();
  const server=createServer(async(req,res)=>{
    res.setHeader('Cache-Control','private, no-store');
    res.setHeader('X-Content-Type-Options','nosniff');
    res.setHeader('Referrer-Policy','same-origin');
    res.setHeader('Content-Security-Policy',"default-src 'self'; object-src 'none'; frame-ancestors 'none'; base-uri 'none'; form-action 'self'");
    if(req.url.split('?')[0]==='/stats.html'){
      res.setHeader('Content-Security-Policy',res.getHeader('Content-Security-Policy')+"; connect-src 'self' https://api.github.com");
    }
    const json=(status,value={})=>{res.writeHead(status,{'Content-Type':'application/json'});res.end(JSON.stringify(value))};
    try {
      if(testers && req.url==='/api/health' && req.method==='GET')return json(200,{testers:true,mailReady:!!send});
      if(preview && req.url==='/api/health' && req.method==='GET')return json(200,{preview:true,mailReady:!!send});
      if(req.headers.host!==new URL(origin).host) return json(403);
      const path=req.url.split('?')[0];
      const post=req.method==='POST';
      if(!post && req.method!=='GET') return json(405);
      if(path==='/api/health' && !post){const ready=!!(file && updates.windows && updates.android);return json(ready?200:503,{ready});}
      if(preview && !post && path==='/account.html'){
        const platform=new URL(req.url,origin).searchParams.get('update');
        if(platform==='android'||platform==='windows'){
          res.writeHead(302,{Location:'/download.html#'+(platform==='android'?'android-update':'variants')});
          return res.end();
        }
      }
      if(path==='/index.html' && !post){res.writeHead(308,{Location:'/'+req.url.slice(path.length)});return res.end();}
      if(!path.startsWith('/api/')) {
        const name=path==='/'?'/index.html':path;
        if(post || !pages.test(name)) return json(404);
        const bytes=await readFile(join(site,name)).catch(()=>null);
        if(!bytes) return json(404);
        if(testers && name==='/release.json')return json(200,{status:'pre-release',requireLogin:true,kits:Object.keys(variants)});
        res.setHeader('Content-Type',types[extname(name)]);
        return res.end(bytes);
      }
      const key=hash((req.headers.cookie||'').split(/; */).find(x=>x.startsWith(cookie+'='))?.slice(cookie.length+1)||'');
      const current=sessions.get(key);
      const user=current?.until>now()?current:null;
      const admin=!!user && user.email===owner;
      const ip=req.socket.remoteAddress;
      if(path==='/api/downloaders'&&!post){
        if(!admin)return json(403);
        if(!allow('people:'+user.id,30,minute))return json(429);
        const page=Number(new URL(req.url,origin).searchParams.get('page')||0);
        if(!Number.isSafeInteger(page)||page<0||page>100000)return json(400);
        const rows=await query(`SELECT a.email, COUNT(d.id) AS total,
          SUM(CASE WHEN d.kind IN ('zip','linux','firewall','standard') THEN 1 ELSE 0 END) AS zip,
          SUM(CASE WHEN d.kind='windows' THEN 1 ELSE 0 END) AS windows,
          SUM(CASE WHEN d.kind='android' THEN 1 ELSE 0 END) AS android
          FROM rl_accounts a LEFT JOIN rl_downloads d ON a.id=d.account
          GROUP BY a.id,a.email ORDER BY a.email LIMIT 26 OFFSET ?`,page*25);
        return json(200,{rows:rows.slice(0,25),more:rows.length>25});
      }
      if(path==='/api/stats' && admin && !allow('stats:'+user.id,12,minute))return json(429);
      let data={};
      if(post) {
        if(req.headers.origin!==origin && !(['/api/activity','/api/app-use','/api/forget-key'].includes(path) && !req.headers.origin)) return json(403);
        const form = ['/api/download','/api/download/windows','/api/download/android','/api/download/linux','/api/download/firewall','/api/download/standard'].includes(path) && req.headers['content-type']==='application/x-www-form-urlencoded';
        if(!form && req.headers['content-type']?.split(';')[0]!=='application/json') return json(415);
        const metric=['/api/activity','/api/app-use','/api/forget-key'].includes(path);
        if(!allow((metric?'reports:':'ip:')+ip,120,minute)){
          res.setHeader('Retry-After','60');
          return json(429);
        }
        let raw='';
        for await (const chunk of req) {raw+=chunk;if(raw.length>2048)return json(413)}
        try { data=form?{}:JSON.parse(raw)??{} } catch {return json(400)}
      }
      const setCookie=(value,age)=>res.setHeader('Set-Cookie',cookie+'='+value+'; HttpOnly; SameSite=Strict; Path=/; Max-Age='+age+(secure?'; Secure':''));
      if(path==='/api/session'&&!post) return json(200,{email:user?.email,admin,mailReady:!!send});
      if(path==='/api/updates'&&!post){
        if(preview)return json(200,await getUpdate());
        const publicData={};
        for(const [platform,item] of Object.entries(updates)){
          publicData[platform]={version:item.version,build:item.build,sha256:item.sha256,bytes:item.bytes};
        }
        return json(200,publicData);
      }
      if(preview && path==='/api/summary' && !post)return json(200,await publicSummary());
      if(query && post && (path==='/api/app-use'||path==='/api/forget-key')){
        if(typeof data.token!=='string'||!/^[a-f0-9]{64}$/.test(data.token))return json(401);
        const digest=hash('android:'+data.token);
        if(path==='/api/app-use'){
          const time=now();
          await query(`INSERT INTO rl_app_usage(digest,last_day,expires) VALUES(?,?,?)
            ON CONFLICT(digest) DO UPDATE SET last_day=excluded.last_day,expires=excluded.expires
            WHERE rl_app_usage.last_day<excluded.last_day`,digest,day(time),time+90*86400000);
          return json(200);
        }
        await query('DELETE FROM rl_app_usage WHERE digest=?',digest);
        if(!req.headers.origin)return json(200);
      }
      if(preview && query && path==='/api/usage-key' && post){
        if(data.consent!==true)return json(400);
        if(!allow('opt:'+ip,10,minute)||!allow('opt-total',500,1440*minute))return json(429);
        const secret=token();
        await query('INSERT INTO rl_opt_in(digest,expires) VALUES(?,?)',hash(secret),now()+90*86400000);
        return json(200,{secret});
      }
      if(preview && query && post && (path==='/api/activity'||path==='/api/forget-key')){
        if(typeof data.token!=='string'||!/^[a-f0-9]{64}$/.test(data.token))return json(401);
        const digest=hash(data.token);
        if(path==='/api/forget-key'){
          await query('DELETE FROM rl_opt_in WHERE digest=?',digest);
          return json(200);
        }
        const rows=await query('UPDATE rl_opt_in SET last_day=? WHERE digest=? AND expires>? RETURNING last_day',day(now()),digest,now());
        return json(rows.length?200:401);
      }
      if(preview && path==='/api/kit'&&!post)return json(200,{available:false});
      if(preview && (path.startsWith('/api/download/') || path==='/api/download' || path==='/api/activity'))return json(404);
      if(path==='/api/kit'&&!post && file) {
        const {path:privatePath,...info}=file;
        return json(200,{...info,variants:Object.fromEntries(Object.entries(variants).map(([id,{filename,bytes,sha256}])=>[id,{filename,bytes,sha256}]))});
      }
      if(path==='/api/send'&&post) {
        if(!send)return json(503);
        const email=String(data.email||'').trim().toLowerCase();
        if(preview && email!==owner)return json(403);
        if(email.length>254 || !/^[a-z0-9._%+-]{1,64}@[a-z0-9.-]+\.[a-z]{2,63}$/.test(email))return json(400);
        const cooldown=limits.get('cool:'+email);
        if(pending.has(email) || cooldown?.until>now()){
          const seconds=pending.has(email)?5:Math.ceil((cooldown.until-now())/1000);
          res.setHeader('Retry-After',seconds);
          return json(429);
        }
        // Every attempt costs abuse budget. Only accepted messages start the resend timer.
        if(!allow('send:'+ip,12,10*minute)||!allow('hour:'+email,5,60*minute)||
           !allow('total',daily,1440*minute))return json(429);
        const id=token(), code=String(randomInt(100000,1000000));
        pending.add(email);
        try {
          await send(email,code);
        } catch(error) {
          const reason=error instanceof BrevoError ? error.message : 'send_failed';
          console.error(new Date().toISOString(),'OTP delivery',reason,
            error instanceof BrevoError ? error.status : '', error instanceof BrevoError && reason==='ip_blocked' ? error.ip ?? '' : '');
          return json(503,{error:!secure && reason==='ip_blocked'?'ip_blocked':'mail_unavailable'});
        } finally {pending.delete(email)}
        limits.set('cool:'+email,{until:now()+minute});
        codes.set(id,{email,code,until:now()+5*minute,tries:0});
        return json(200,{id});
      }
      if(path==='/api/verify'&&post) {
        const entry=codes.get(data.id);
        if(!entry || entry.until<=now()) return json(401);
        if(++entry.tries>=5) codes.delete(data.id);
        if(typeof data.code!=='string'||!/^\d{6}$/.test(data.code)||
          !timingSafeEqual(Buffer.from(data.code),Buffer.from(entry.code)))return json(401);
        codes.delete(data.id);
        const [account]=await query('INSERT INTO rl_accounts(id,email,verified) VALUES(?,?,?) ON CONFLICT(email) DO UPDATE SET email=excluded.email RETURNING id',token(),entry.email,now());
        const sid=token(), age=entry.email===owner?1800:86400;
        sessions.delete(key);
        sessions.set(hash(sid),{email:entry.email,id:account.id,until:now()+age*1000});
        setCookie(sid,age);
        return json(200);
      }
      if(path==='/api/activity'&&post) {
        if(typeof data.token!=='string'||! /^[a-f0-9]{64}$/.test(data.token))return json(401);
        const rows=await query('SELECT account FROM rl_clients WHERE token=? AND expires>?',hash(data.token),now());
        if(!rows.length)return json(401);
        await query('INSERT INTO rl_activity(account,day) VALUES(?,?) ON CONFLICT DO NOTHING',rows[0].account,day(now()));
        return json(200);
      }
      if(!user)return json(401);
      if(path==='/api/logout'&&post) {sessions.delete(key);setCookie('',0);return json(200)}
      if(path==='/api/delete'&&post) {
        if(data.confirm!==true) return json(400);
        await query('DELETE FROM rl_accounts WHERE id=?',user.id);
        for(const [k,s] of sessions) if(s.id===user.id) sessions.delete(k);
        for(const [k,c] of codes) if(c.email===user.email) codes.delete(k);
        setCookie('',0);
        return json(200);
      }
      if(path==='/api/link'&&post) {
        const secret=token();
        await query('INSERT INTO rl_clients(token,account,expires) VALUES(?,?,?) ON CONFLICT(account) DO UPDATE SET token=excluded.token,expires=excluded.expires',hash(secret),user.id,now()+90*86400000);
        return json(200,{secret});
      }
      if(path==='/api/unlink'&&post) {
        await query('DELETE FROM rl_clients WHERE account=?',user.id);
        return json(200);
      }
      const download=path.match(/^\/api\/download(?:\/(windows|android|linux|firewall|standard))?$/);
      if(download && post) {
        const kind=download[1]||'zip';
        const artifact=kind==='zip'?file:variants[kind]??updates[kind];
        if(!artifact)return json(404);
        if(!allow('file:'+user.id,5,10*minute))return json(429);
        const source=artifact.stream ? await artifact.stream() : createReadStream(artifact.path);
        if(res.destroyed || sessions.get(key)!==user || user.until<=now()){
          source.destroy();
          if(!res.destroyed) return json(401);
          return;
        }
        res.writeHead(200,{'Content-Type':artifact.filename.endsWith('.zip')?'application/zip':'application/octet-stream','Content-Disposition':'attachment; filename="'+artifact.filename+'"','Content-Length':artifact.bytes});
        await pipeline(source,res);
        if(res.writableFinished) await query('INSERT INTO rl_downloads(id,account,version,sent,kind) VALUES(?,?,?,?,?)',token(),user.id,artifact.version,now(),kind);
        return;
      }
      if(path==='/api/stats'&&!post) {
        if(!admin)return json(403);
        const today=day(now()), start=day(now()-29*86400000);
        const [counts]=await query(`SELECT (SELECT COUNT(*) FROM rl_accounts) AS verified,
          (SELECT COUNT(*) FROM rl_downloads) AS downloads,
          (SELECT COUNT(DISTINCT account) FROM rl_downloads) AS unique_downloads,
          (SELECT COUNT(DISTINCT account) FROM rl_activity WHERE day BETWEEN ? AND ?) AS active,
          (SELECT COUNT(*) FROM rl_activity WHERE day=?) AS today`,start,today,today);
        const recent=await query('SELECT day,COUNT(*) AS users FROM rl_activity WHERE day BETWEEN ? AND ? GROUP BY day ORDER BY day DESC',start,today);
        const versions=await query('SELECT kind,version,COUNT(*) AS downloads,COUNT(DISTINCT account) AS accounts FROM rl_downloads GROUP BY kind,version');
        return json(200,{counts,recent,versions});
      }
      return json(404);
    } catch {console.error('Portal operation failed');if(!res.headersSent)json(503);else res.destroy()}
  });
  server.on('close',()=>{clearInterval(sweep);updates.close?.()});
  return server;
}

if(import.meta.main) {
  const env=process.env;
  const preview=env.PORTAL_MODE==='owner-preview';
  const origin=env.PORTAL_ORIGIN || env.RENDER_EXTERNAL_URL || 'http://127.0.0.1:8082';
  const local=origin==='http://127.0.0.1:8082';
  const owner=(env.PORTAL_ADMIN||'').trim().toLowerCase();
  const send=env.BREVO_API_KEY && env.PORTAL_SENDER ? (email,code)=>sendCode(env,email,code) : null;
  const testers=env.PORTAL_MODE==='testers';
  if(preview || testers){
    if(local || !origin.startsWith('https://') || new URL(origin).origin!==origin)throw Error('Set HTTPS portal origin');
    const ready=!!(owner && send && env.PORTAL_DATABASE_URL);
    if(testers && !ready)throw Error('Tester login requires mail, owner and database');
    const variants=testers?await testerKits(JSON.parse(await readFile(join(site,'release.json'),'utf8')).publicDownloads):{};
    const db=env.PORTAL_DATABASE_URL?await store(null,env.PORTAL_DATABASE_URL):{};
    portal({...db,origin,owner,preview,testers,variants,file:variants.standard,send:ready?send:null}).listen(Number(env.PORT||8082),'0.0.0.0');
  } else {
  if(!local && (!origin.startsWith('https://') || new URL(origin).origin!==origin || !owner || !env.PORTAL_DATABASE_URL || !send))
    throw Error('Missing production configuration');
  let file;
  if(local) {
    const info=JSON.parse(await readFile(join(import.meta.dirname,'private/kit.json'),'utf8'));
    if(!/^\d+(?:\.\d+)?$/.test(String(info.rc)))throw Error('Bad preview version');
    const name='RemoteLink-RC'+info.rc+'-private-preview.zip';
    file=await kit(join(import.meta.dirname,'private',name), info.sha256,name,'RC'+info.rc);
  } else {
    for(const page of ['privacy','terms']) {
      if(/draft for pre-release|replace this draft|has not been configured/i.test(await readFile(join(site,page+'.html'),'utf8')))
        throw Error('Review privacy and terms before publication');
    }
    const release=JSON.parse(await readFile(join(site,'release.json'),'utf8'));
    const v=release.package?.version;
    if(release.status!=='published'|| !/^\d+\.\d+\.\d+$/.test(v)||release.package.downloadUrl!=='/api/download'||release.windows?.downloadUrl)
      throw Error('Only approved private packages are supported');
    file=await kit(env.PORTAL_ZIP,release.package.sha256,'RemoteLink-'+v+'-setup.zip',v);
    file.androidBuild=release.package.androidBuild;
  }
  const variants=local?await loadVariants(join(import.meta.dirname,'private'),file.version):{};
  const updates=await loadUpdates(file,local);
  const usePostgres=!local || !!env.PORTAL_DATABASE_URL || process.argv.includes('--postgres');
  if(local && !usePostgres && existsSync(join(import.meta.dirname,'private','neon.enabled')))
    throw Error('Neon enabled. Start with --env-file=portal/.env.local and check PORTAL_DATABASE_URL.');
  if(usePostgres && !env.PORTAL_DATABASE_URL) throw Error('PORTAL_DATABASE_URL required for PostgreSQL');
  const db=await store(join(import.meta.dirname,'accounts.sqlite'),usePostgres?env.PORTAL_DATABASE_URL:null);
  console.log('Portal database:',usePostgres?'PostgreSQL':'local SQLite');
  portal({...db,origin,file,owner,send,updates,variants}).listen(local?8082:Number(env.PORT||8082),local?'127.0.0.1':'0.0.0.0');
  }
}
