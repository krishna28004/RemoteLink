import {readFile} from 'node:fs/promises';

// Count current and archived test ZIPs once each. Keep GitHub outages separate from activity.
export async function zipCounts(urls,request=fetch,history={}){
  const response=await request('https://api.github.com/repos/krishna28004/RemoteLink/releases?per_page=100',{
    headers:{'User-Agent':'RemoteLink-portal'},signal:AbortSignal.timeout(8000)
  });
  if(!response.ok)throw Error('GitHub unavailable');
  const assets=(await response.json()).flatMap(r=>r.assets);
  const counts={};
  for(const id of ['standard','firewall','linux']){
    const links=new Set([urls[id],...(history?.[id]??[])]);
    counts[id]=0;
    for(const link of links){
      const count=assets.find(a=>a.browser_download_url===link)?.download_count;
      if(!Number.isSafeInteger(count)||count<0)throw Error('Missing ZIP count');
      counts[id]+=count;
    }
  }
  return counts;
}

export function summary(query,now,load=async()=>{
  const release=JSON.parse(await readFile(new URL('../website/release.json',import.meta.url),'utf8'));
  return zipCounts(release.publicDownloads,fetch,release.previousDownloads);
}){
  let pending,until=0;
  return ()=>{
    if(pending && now()<until)return pending;
    const time=now();
    until=time+300000;
    pending=Promise.allSettled([load(),(async()=>{
      if(!query)throw Error('Database unavailable');
      await query('DELETE FROM rl_opt_in WHERE expires<=?',time);
      await query('DELETE FROM rl_app_usage WHERE expires<=?',time);
      const start=new Date(time-29*86400000).toISOString().slice(0,10);
      const [row]=await query('SELECT COUNT(*) AS total FROM rl_app_usage WHERE last_day>=? AND expires>?',start,time);
      return Number(row.total);
    })()]).then(([downloads,activity])=>({
      downloads:downloads.value??null,active:activity.value??null,checked:time
    }));
    return pending;
  };
}
