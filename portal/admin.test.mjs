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
