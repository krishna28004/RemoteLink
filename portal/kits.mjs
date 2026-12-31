import {createHash} from 'node:crypto';
import {createReadStream,createWriteStream} from 'node:fs';
import {mkdtemp,unlink} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {pipeline} from 'node:stream/promises';

const releases={
  standard:['Windows RC28 + Android 4047',129032657,'c778ca25cc5a0ab65e290b9062948a77dd506b2cd0df48d13992b6385877b608'],
  firewall:['Windows Network RC28 + Android 4047',129032860,'285686d7b5f43ec1fe19e77513ea992110b1e004a206db8203c108b04fca6914'],
  linux:['Linux LAN v1 + Android 4047',110155790,'996351c12ab5b6b8cf755f1f8c416c24c343196526accaa0230bdd892f7a7b5f']
};

export function cachedKit(url,metadata,path,request=fetch){
  let ready;
  async function prepare(){
    const digest=createHash('sha256');
    let size=0;
    const response=await request(url,{signal:AbortSignal.timeout(100000)});
    if(response.status!==200 || !response.body) throw Error('Kit unavailable');
    try{
      await pipeline(response.body,async function*(source){
        for await(const chunk of source){
          size+=chunk.length;
          if(size>metadata.bytes) throw Error('Oversize kit');
          digest.update(chunk);
          yield chunk;
        }
      },createWriteStream(path,{flags:'wx',mode:0o600}));
      if(size!==metadata.bytes || digest.digest('hex')!==metadata.sha256) throw Error('Invalid kit');
    }catch(error){
      await unlink(path).catch(()=>{});
      throw error;
    }
  }
  return {...metadata,async stream(){
    ready??=prepare().catch(error=>{ready=undefined;throw error});
    await ready;
    return createReadStream(path);
  }};
}

export async function testerKits(urls){
  const dir=await mkdtemp(join(tmpdir(),'rl-test-'));
  const variants={};
  for(const [id,[version,bytes,sha256]] of Object.entries(releases)){
    const url=new URL(urls[id]);
    if(url.origin!=='https://github.com'||!/^\/krishna28004\/RemoteLink\/releases\/download\/[a-z0-9-]+\/RemoteLink-[a-zA-Z0-9-]+\.zip$/.test(url.pathname)) throw Error('Invalid kit URL');
    const filename=url.pathname.split('/').pop();
    variants[id]=cachedKit(url,{version,bytes,sha256,filename},join(dir,filename));
  }
  return variants;
}
