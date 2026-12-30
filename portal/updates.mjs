import {openPromise} from 'yauzl';
import {createHash} from 'node:crypto';

// Only offer files embedded in the checksum-verified kit. No path comes from the browser.
export async function loadUpdates(file,local){
  const zip=await openPromise(file.path,{autoClose:false});
  const updates={};
  try{
    const names=new Set();
    let sums;
    for await(const entry of zip.eachEntry()){
      const name=entry.fileName;
      if(names.has(name)||names.size>=4||entry.uncompressedSize>512*1024*1024)throw Error('Invalid kit entries');
      names.add(name);
      if(name==='START HERE.txt'){if(!entry.uncompressedSize)throw Error('Empty setup guide');continue;}
      if(name==='SHA256SUMS.txt'){
        if(entry.uncompressedSize>4096)throw Error('Invalid checksums');
        let text='';
        for await(const chunk of await zip.openReadStreamPromise(entry))text+=chunk.toString('ascii');
        sums=text.trim().split(/\r?\n/);
        continue;
      }
      const win=local?/^RemoteLink-(\d+\.\d+\.\d+-rc\.\d+(?:\.\d+)?)-win-x64-unsigned\.exe$/.exec(name):name==='RemoteLink Setup.exe';
      const apk=local?/^RemoteLink-(\d+)-universal-debug-signed-preview\.apk$/.exec(name):name==='RemoteLink Android.apk';
      const kind=win?'windows':'android';
      if((!win&&!apk)||updates[kind]||!entry.uncompressedSize)throw Error('Unexpected binary');
      const digest=createHash('sha256');
      for await(const chunk of await zip.openReadStreamPromise(entry))digest.update(chunk);
      const build=apk?(local?Number(apk[1]):file.androidBuild):undefined;
      if(apk&&(!Number.isSafeInteger(build)||build<=0))throw Error('Missing Android version code');
      const version=local&&win?win[1]:local?'build '+build:file.version;
      updates[kind]={version,build,bytes:entry.uncompressedSize,sha256:digest.digest('hex'),
        filename:local?name:'RemoteLink-'+version+(win?'-Setup.exe':'-Android.apk'),
        entry:name,stream:()=>zip.openReadStreamPromise(entry)};
    }
    if(!names.has('START HERE.txt')||!updates.windows||!updates.android||
       !Object.values(updates).every(item=>sums?.some(line=>line.slice(0,64).toLowerCase()===item.sha256&&line.slice(64)==='  '+item.entry)))
      throw Error('Incomplete kit or invalid component checksum');
    Object.defineProperty(updates,'close',{value:()=>zip.close()});
    return updates;
  }catch(error){zip.close();throw error}
}
