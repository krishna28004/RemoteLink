import {createHash} from 'node:crypto';
import {createReadStream,createWriteStream} from 'node:fs';
import {mkdtemp,unlink} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {pipeline} from 'node:stream/promises';

const releases={
  standard:['Windows RC28',145235072,'13faf4cd6b329debdcf49a2f3801f0a74588c685e14d8359f0b92c2e0a34d3ac'],
  firewall:['Windows Network RC28',145235948,'e786c0e0e83625caa0b7aca5630ebcac6163a970cde4a6cfb142d4151fa508da'],
  linux:['Linux LAN v1',110155433,'23b6943588695342bf887514a7657802d8c13a6c45cb384cddef024a8ab6ab8f']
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
