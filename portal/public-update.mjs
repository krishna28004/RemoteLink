import {readFile} from 'node:fs/promises';

// Only announce the signed APK when the release host confirms the exact bytes.
export function updateLookup(request=fetch, clock=Date.now){
  let pending,until=0;
  return ()=>{
    if(pending && clock()<until)return pending;
    until=clock()+300000;
    pending=(async()=>{
      const {android}=JSON.parse(await readFile(new URL('../website/release.json',import.meta.url),'utf8'));
      const {version,build,bytes,sha256}=android;
      if(!Number.isSafeInteger(build)||build<=0||!Number.isSafeInteger(bytes)||bytes<=0||!/^[a-f0-9]{64}$/.test(sha256))return {};
      const tag='android-'+build+'-test';
      const url='https://github.com/krishna28004/RemoteLink/releases/download/'+tag+'/RemoteLink-'+build+'-universal-release.apk';
      const response=await request('https://api.github.com/repos/krishna28004/RemoteLink/releases/tags/'+tag,{
        redirect:'error',signal:AbortSignal.timeout(5000),headers:{'User-Agent':'RemoteLink-portal'}
      });
      if(!response.ok)return {};
      const release=await response.json();
      const asset=release.assets.find(a=>a.browser_download_url===url);
      if(release.draft||release.tag_name!==tag||asset?.state!=='uploaded'||asset.size!==bytes||asset.digest!=='sha256:'+sha256)return {};
      return {android:{version,build,bytes,sha256,url}};
    })().catch(()=>({}));
    return pending;
  };
}
export const publicUpdate=updateLookup();
