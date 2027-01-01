import {chromium} from 'playwright-core';
import {test} from 'node:test';
import assert from 'node:assert/strict';
import {once} from 'node:events';
import {randomInt} from 'node:crypto';
import {store} from './store.mjs';
import {portal} from './server.mjs';

test('owner metrics and ordinary account isolation in Chrome',async t=>{
  const db=await store(':memory:');
  const port=randomInt(30000,49000),origin='http://127.0.0.1:'+port;
  const owner='owner@example.org';
  let code;
  const server=portal({...db,origin,owner,file:{version:'RC26'},send:async(_,c)=>{code=c}});
  server.listen(port,'127.0.0.1');
  await once(server,'listening');
  t.after(async()=>{server.close();await db.close()});
  const browser=await chromium.launch({channel:'chrome',headless:true});
  t.after(()=>browser.close());
  for(const email of ['user@example.org',owner]){
    const page=await browser.newPage({viewport:{width:360,height:800}});
    page.setDefaultTimeout(6000);
    await page.goto(origin+'/account.html');
    await page.locator('[name=email]').fill(email);
    await page.locator('#login button').click();
    await page.locator('[name=code]').waitFor();
    await page.locator('[name=code]').fill(code);
    await page.locator('#verify button').first().click();
    await page.locator('#member').waitFor();
    if(email===owner){
      await page.locator('#dashboard').waitFor();
      assert.equal(await page.locator('#people tr').count(),2);
      assert.deepEqual(await page.locator('#metrics strong').allTextContents(),['2','0','0','0','0']);
      assert.ok(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth));
    }else{
      assert.equal(await page.locator('#dashboard').isVisible(),false);
      assert.equal((await page.request.get(origin+'/api/stats')).status(),403);
    }
    await page.close();
  }
});

test('tester chooser keeps the selected ZIP across sign-in in Chrome',async t=>{
  const db=await store(':memory:');
  const port=randomInt(30000,49000),origin='http://127.0.0.1:'+port;
  const variants={};
  for(const id of ['standard','linux','firewall']){
    variants[id]={filename:id+'.zip',version:'v1',sha256:'a'.repeat(64),bytes:1};
  }
  let code;
  const server=portal({...db,origin,owner:'owner@example.org',testers:true,variants,file:variants.standard,send:async(_,c)=>{code=c}});
  server.listen(port,'127.0.0.1');
  await once(server,'listening');
  t.after(async()=>{server.close();await db.close()});
  const browser=await chromium.launch({channel:'chrome',headless:true});
  t.after(()=>browser.close());
  const page=await browser.newPage();
  page.setDefaultTimeout(6000);
  for(const id of ['linux','standard','firewall']){
    await page.goto(origin+'/download.html');
    await page.locator('#'+id+'-kit[href]').click();
    await page.waitForURL(origin+'/account.html?kit='+id);
    if(id==='linux'){
      await page.locator('[name=email]').fill('tester@example.org');
      await page.locator('#login button').click();
      await page.locator('[name=code]').waitFor();
      await page.locator('[name=code]').fill(code);
      await page.locator('#verify button').first().click();
    }
    await page.locator('#get-kit[action="/api/download/'+id+'"] button[name=download]').waitFor();
  }
});

test('stats show GitHub counts when the hosting provider cannot retrieve them',async t=>{
  const port=randomInt(30000,49000),origin='http://127.0.0.1:'+port;
  const server=portal({origin,preview:true});
  server.listen(port,'127.0.0.1');
  await once(server,'listening');
  t.after(()=>server.close());
  const browser=await chromium.launch({channel:'chrome',headless:true});
  t.after(()=>browser.close());
  const page=await browser.newPage();
  const release=await (await fetch(origin+'/release.json')).json();
  await page.route('**/api/summary',route=>route.fulfill({json:{downloads:null,active:2}}));
  await page.route('https://api.github.com/**',route=>route.fulfill({headers:{'access-control-allow-origin':'*'},json:[{assets:[...Object.values(release.publicDownloads),...Object.values(release.previousDownloads??{}).flat()].map((url,i)=>({browser_download_url:url,download_count:i<3?i+1:0}))}]}));
  await page.goto(origin+'/stats.html');
  await page.getByText('6 ZIP downloads',{exact:true}).waitFor({state:'visible',timeout:6000});
  assert.equal(await page.locator('#active').textContent(),'2 active Android installations');
});

test('preview update link, ZIP fallback and checksums at phone and desktop widths',async t=>{
  const port=randomInt(30000,49000),origin='http://127.0.0.1:'+port;
  let update={};
  const server=portal({origin,preview:true,getUpdate:async()=>update});
  server.listen(port,'127.0.0.1');
  await once(server,'listening');
  t.after(()=>server.close());
  const browser=await chromium.launch({channel:'chrome',headless:true});
  t.after(()=>browser.close());
  const {publicDownloads,android}=await (await fetch(origin+'/release.json')).json();
  const url=publicDownloads.standard.replace(/Windows-(\d+)\.zip$/,'$1-universal-release.apk');
  for(const width of [360,1280]){
    const page=await browser.newPage({viewport:{width,height:800}});
    page.setDefaultTimeout(5000);
    for(const target of [null,'https://example.org/fake.apk',url]){
      update=target?{android:{...android,url:target}}:{};
      await page.goto(origin+'/account.html?update=android',{waitUntil:'networkidle'});
      assert.equal(page.url(),origin+'/download.html#android-update');
      assert.equal(await page.isVisible('#android-direct'),target===url);
      assert.equal(await page.isVisible('#android-fallback'),target!==url);
      for(const [id,link] of Object.entries(publicDownloads))assert.equal(await page.getAttribute('#'+id+'-kit','href'),link);
      await page.click('#package-details summary');
      assert.equal(await page.locator('#package-integrity p').count(),4);
      assert.ok(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth));
    }
    await page.close();
  }
});
