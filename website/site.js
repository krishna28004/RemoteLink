// Only the account service can deliver the private kit.
async function localKit() {
  if (typeof location === 'undefined' || location.origin !== 'http://127.0.0.1:8082') return;
  const response = await fetch('/api/kit', {cache:'no-store', redirect:'error'});
  if (!response.ok) return;
  const kit = await response.json();
  if (!/^RC[0-9]+(?:[.][0-9]+)?$/.test(kit.version) || !/^[a-f0-9]{64}$/.test(kit.sha256) ||
      !Number.isSafeInteger(kit.bytes) || kit.bytes <= 0) return;
  return {...kit, version:kit.version + ' · ' + Math.ceil(kit.bytes/1e6) + ' MB'};
}

async function configureDownloads() {
  try {
    const response = await fetch('release.json', { cache: 'no-store' });
    if (!response.ok) throw Error('Release metadata unavailable');
    const release = await response.json();
    if (release.publicDownloads || release.requireLogin === true) {
      const urls = release.publicDownloads;
      const verified = release.requireLogin === true;
      for (const id of ['standard', 'linux', 'firewall']) {
        if (verified) {
          if (!release.kits?.includes(id)) continue;
        }
        const url = verified ? null : new URL(urls[id]);
        if (!verified && (url.origin !== 'https://github.com' ||
            !/^\/krishna28004\/RemoteLink\/releases\/download\/[a-z0-9-]+\/RemoteLink-[a-zA-Z0-9-]+\.zip$/.test(url.pathname))) continue;
        const target = verified ? 'account.html?kit=' + id : url.href;
        const link = document.querySelector('#' + id + '-kit');
        if (link) link.href = target;
        const primary = document.querySelector('#package-download');
        if (primary && id === 'standard') {
          primary.href = target;
          primary.removeAttribute('aria-disabled');
        }
      }
      if (!verified && document.querySelector('#android-update')) {
        document.querySelector('#android-update').hidden=false;
        const details=document.querySelector('#package-details');
        const list=document.querySelector('#package-integrity');
        const files={...release.files,android:release.android};
        for(const [id,title] of Object.entries({standard:'Windows ZIP',firewall:'Windows Network ZIP',linux:'Linux ZIP',android:'Android APK'})){
          const item=files[id];
          if(!/^[a-f0-9]{64}$/.test(item?.sha256)||!Number.isSafeInteger(item.bytes)||item.bytes<=0)continue;
          const line=document.createElement('p');
          line.textContent=title+' · '+(item.bytes/1048576).toFixed(1)+' MiB · SHA-256 '+item.sha256;
          list.append(line);
          details.hidden=false;
        }
        fetch('/api/updates',{cache:'no-store',redirect:'error'}).then(r=>r.ok?r.json():{}).then(({android})=>{
          const expected=release.android;
          if(!android || android.build!==expected.build || android.sha256!==expected.sha256 || android.bytes!==expected.bytes)return;
          const link=document.querySelector('#android-direct');
          const base='https://github.com/krishna28004/RemoteLink/releases/download/android-'+expected.build+'-test/';
          if(android.url!==base+'RemoteLink-'+expected.build+'-universal-release.apk')return;
          link.href=android.url;
          link.hidden=false;
          document.querySelector('#android-fallback').hidden=true;
        }).catch(()=>{});
      }
      const summary = document.querySelector('#release-summary');
      if (summary) summary.textContent = (verified ? 'Verify your email once per session. ' : '') +
        'Test builds. Windows installers are unsigned. Keep security protections on.';
      return;
    }
    const releasePublished = release.status === 'published';
    const preview = release.status === 'pre-release' ? await localKit() : null;
    const bundle = preview || release.package || {};
    const hero = document.querySelector('#hero-download');
    const bundleLink = document.querySelector('#package-download');
    const bundleInfo = document.querySelector('#package-integrity');
    const validBundle = !!preview || releasePublished && typeof bundle.version === 'string' && /^\d+\.\d+\.\d+$/.test(bundle.version ?? '') &&
        bundle.downloadUrl === '/api/download' &&
        /^[a-fA-F0-9]{64}$/.test(bundle.sha256 ?? '');
    if (validBundle && hero) {
      hero.href = 'account.html?download=1';
      hero.textContent = preview ? 'Download preview ZIP' : 'Download complete setup ZIP';

    }
    if (validBundle && bundleLink) {
      bundleLink.href = 'account.html?download=1';
      if (preview) {

        const summary = document.querySelector('#release-summary');
        if (summary) summary.textContent = `Existing debug preview users can update here. New phone? Choose the Windows ZIP below. Windows is unsigned. Stop if blocked.`;
      }
      const label = document.querySelector('#kit-label');
      const version = document.querySelector('#kit-version');
      if (label && version) {
        label.textContent = 'Download ZIP';
        version.textContent = bundle.version;
      } else {
        bundleLink.textContent = 'Download ZIP · ' + bundle.version;
      }
      const details = document.querySelector('#package-details');
      if (details) details.hidden = false;
      bundleLink.classList.remove('is-disabled');
      bundleLink.removeAttribute('aria-disabled');
      if (bundleInfo) bundleInfo.textContent = 'SHA-256: ' + bundle.sha256.toLowerCase();
    }
    if(validBundle && typeof document.createElement==='function'){
      const variants=document.querySelector('#variants');
      if(variants && preview?.variants){
        for(const id of ['standard','linux','firewall']){
          const item=preview.variants[id];
          if(!item)continue;
          const a=document.querySelector('#'+id+'-kit');
          a.href='account.html?kit='+id;
          a.textContent+=' · '+Math.ceil(item.bytes/1e6)+' MB';
          variants.hidden=false;
        }
      }
      const windowsButton=document.querySelector('#windows-download');
      const apkButton=document.querySelector('#apk-download');
      for(const [button,platform,label] of [[windowsButton,'windows','Windows installer'],[apkButton,'android','Android APK']]){
        if(!button)continue;
        button.hidden=false;
        button.href='account.html?update='+platform;
        button.removeAttribute('aria-disabled');
        button.textContent=label;
      }
      for(const button of [bundleLink,hero,windowsButton,apkButton]){
        button?.addEventListener('click',async event=>{
          if(event.ctrlKey||event.metaKey||event.shiftKey||event.altKey)return;
          event.preventDefault();
          try {
            const session=await fetch('/api/session',{cache:'no-store',redirect:'error'});
            if(session.ok && (await session.json()).email){
              const form=document.createElement('form');
              form.action='/api/download'+(button===windowsButton?'/windows':button===apkButton?'/android':'');
              form.method='post';
              document.body.append(form);form.submit();form.remove();
              return;
            }
          }catch{}
          location.assign(button.href);
        });
      }
    }
    const android = release.android ?? {};
    const playUrl = typeof android.playStoreUrl === 'string' ? android.playStoreUrl : '';
    const play = document.querySelector('#play-store-link');
    const androidVersion = document.querySelector('#android-version');
    const qrBlock = document.querySelector('#play-store-qr');
    const qrImage = document.querySelector('#play-store-qr-image');
    const validPlayUrl = android.applicationId === 'io.github.krishna28004.remotelink_android' &&
      playUrl === 'https://play.google.com/store/apps/details?id=io.github.krishna28004.remotelink_android';
    if (releasePublished && (validBundle || validPlayUrl)) {
      const summary = document.querySelector('#release-summary');
      if (summary) summary.textContent = validBundle ? 'Verify your email to get the complete kit for both devices.' : 'Choose an available download below. You need both apps for PC pairing.';
      const label = document.querySelector('#platform-label');
      if (label) label.textContent = 'Windows + Android';
    }
    if (releasePublished && play && validPlayUrl) {
      play.hidden=false;
      play.href = playUrl;
      play.textContent = 'Get it on Google Play';
      play.classList.remove('is-disabled');
      play.removeAttribute('aria-disabled');
      if (androidVersion) androidVersion.textContent = android.version
        ? `Google Play · Version ${android.version}` : 'Official Google Play listing';
      if (qrBlock && qrImage && typeof android.installQrImage === 'string' &&
          /^assets\/[A-Za-z0-9._-]+\.png$/.test(android.installQrImage)) {
        qrImage.onerror = () => { qrBlock.hidden = true; };
        qrImage.src = android.installQrImage;
        qrBlock.hidden = false;
      }
    }
  } catch (_) {
    const summary = document.querySelector('#release-summary');
    if (summary) summary.textContent = 'Could not check downloads. Refresh this page to try again.';
  }
}

configureDownloads();
