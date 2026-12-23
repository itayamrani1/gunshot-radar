/* The public site's storage. Everyone reads; whoever opened the edit link can also write.
   Content and uploaded files live in a separate repository, so an edit key can never touch the site's own code.
   Every save is a commit there, so anything that was changed or deleted can be brought back. */
(()=>{
  const REPO='itayamrani1/gunshot-radar-files',API='https://api.github.com/repos/'+REPO+'/contents/',RAW='https://raw.githubusercontent.com/'+REPO+'/main/';
  const mem={get:k=>{try{return localStorage.getItem(k)||''}catch{return ''}},set:(k,v)=>{try{v?localStorage.setItem(k,v):localStorage.removeItem(k)}catch{}}};
  /* The key arrives after the # of the edit link, which browsers never send to a server. It leaves the address bar at once. */
  let key=mem.get('edit-key'),fresh=false;
  const m=/^#edit=(github_pat_\w{20,})$/.exec(location.hash);
  if(m){key=m[1];fresh=true;mem.set('edit-key',key);history.replaceState(null,'',location.pathname+'#contents')}
  addEventListener('hashchange',()=>{if(/^#edit=github_pat_/.test(location.hash))location.reload()});
  let D=window.SITE_DATA,sha=null,ok=false,online=false;
  const subs=[],later=f=>setTimeout(f,0);
  const err=(code,say)=>Object.assign(new Error(code),{code,say});
  const enc=new TextEncoder(),b64=b=>new Promise((y,n)=>{const r=new FileReader();r.onload=()=>y(r.result.slice(r.result.indexOf(',')+1));r.onerror=n;r.readAsDataURL(b)});
  const from64=t=>new TextDecoder().decode(Uint8Array.from(atob(t.replace(/\s/g,'')),c=>c.charCodeAt(0)));
  const fail=s=>s===401||s===403?err('denied','קישור העריכה כבר לא פעיל. בקש קישור חדש ממי ששלח לך אותו.'):s===409||s===422?err('conflict','מישהו אחר שמר באותו רגע. נסה שוב.'):s===413?err('too_large','הקובץ גדול מדי.'):err('net','השמירה לא הצליחה. בדוק את החיבור לאינטרנט ונסה שוב.');
  /* XMLHttpRequest rather than fetch, because it reports upload progress. */
  const call=(method,path,body,progress)=>new Promise((y,n)=>{
    const x=new XMLHttpRequest();x.open(method,API+path+(method==='GET'?'?ref=main&t='+Date.now():''));
    x.setRequestHeader('Accept','application/vnd.github+json');x.setRequestHeader('Authorization','Bearer '+key);
    if(progress)x.upload.onprogress=e=>e.lengthComputable&&progress(e.loaded/e.total);
    x.onload=()=>{let j=null;try{j=JSON.parse(x.responseText)}catch{}x.status<300?y(j):n(Object.assign(fail(x.status),{status:x.status}))};
    x.onerror=()=>n(fail(0));x.send(body?JSON.stringify(body):null)});
  const snap=p=>({id:p.split('/').pop(),exists:p in D,data:()=>D[p],metadata:{fromCache:false}});
  const list=c=>({docs:Object.keys(D).filter(k=>k.startsWith(c+'/')).map(snap),metadata:{fromCache:false}});
  const tell=()=>subs.forEach(f=>f());
  /* Page pictures are made by a job in the files repository. Editors ask for them fresh, visitors from the public copy. */
  async function pics(){
    try{const j=ok?JSON.parse(from64((await call('GET','pages/index.json')).content)):await get(RAW+'pages/index.json',{cache:'no-cache'}).then(r=>r.ok?r.json():{});
      const a=JSON.stringify(j);if(a!==JSON.stringify(window.SITE.pages)){window.SITE.pages=j;tell()}}catch{}
  }
  let watching=0;
  function watch(){clearInterval(watching);let n=0;watching=setInterval(()=>{pics();if(++n>18)clearInterval(watching)},20000)}
  async function pull(){
    if(key){
      try{const r=await call('GET','content.json');sha=r.sha;D=JSON.parse(from64(r.content)).docs;ok=online=true;return}
      catch(e){if(e.status===401||e.status===403){key='';mem.set('edit-key','');window.SITE.expired=true}}
    }
    const c=new AbortController(),t=setTimeout(()=>c.abort(),6000);
    try{const r=await fetch(RAW+'content.json',{cache:'no-cache',signal:c.signal});if(r.ok){D=(await r.json()).docs;online=true}}catch{}finally{clearTimeout(t)}
  }
  const apply=(d,o)=>{const x={...d};if(o.op==='delete')delete x[o.path];else x[o.path]=o.op==='update'?{...(d[o.path]||{}),...o.data}:o.data;return x};
  /* One save at a time. If someone else saved first, take their version, put this change on top and try again. */
  let line=Promise.resolve();
  const write=(o,note)=>line=line.catch(()=>{}).then(async()=>{
    for(let i=0;;i++){
      if(!sha||i)await call('GET','content.json').then(r=>{sha=r.sha;D=JSON.parse(from64(r.content)).docs},e=>{if(e.status!==404)throw e});
      const next=apply(D,o),content=await b64(new Blob([enc.encode(JSON.stringify({docs:next},null,1))]));
      try{const r=await call('PUT','content.json',{message:note+who(),content,branch:'main',...(sha?{sha}:{})});sha=r.content.sha;D=next;tell();return}
      catch(e){if(e.status!==409&&e.status!==422||i>3)throw e;await new Promise(z=>setTimeout(z,300+Math.random()*700))}
    }
  });
  const who=()=>{const n=mem.get('edit-name');return n?' ('+n+')':''};
  const id=()=>[...crypto.getRandomValues(new Uint8Array(8))].map(b=>(b%36).toString(36)).join('');
  const doc=p=>({id:p.split('/').pop(),onSnapshot(f){const g=()=>f(snap(p));ready.then(()=>later(g));subs.push(g);return()=>{}},set:d=>write({op:'set',path:p,data:d},'Save '+p),update:d=>write({op:'update',path:p,data:d},'Update '+p),delete:()=>write({op:'delete',path:p},'Delete '+p)});
  const db={doc,collection:c=>({doc:i=>doc(c+'/'+(i||id())),limit(){return this},onSnapshot(f){const g=()=>f(list(c));ready.then(()=>later(g));subs.push(g);return()=>{}}})};
  const assets={
    async upload(blob,{name,progress}){
      const x=(/\.([a-z0-9]{1,8})$/i.exec(name)?.[1]||'bin').toLowerCase(),base=name.replace(/\.[^.]*$/,'').normalize('NFKD').replace(/[^A-Za-z0-9]+/g,'-').replace(/^-+|-+$/g,'').slice(0,40),path='uploads/'+id()+(base?'-'+base:'')+'.'+x;
      const content=await b64(blob);
      await (line=line.catch(()=>{}).then(()=>call('PUT',path,{message:'Upload '+name+who(),content,branch:'main'},progress)));
      return {path,sizeBytes:blob.size}},
    delete:path=>line=line.catch(()=>{}).then(async()=>{const r=await call('GET',path);await call('DELETE',path,{message:'Delete '+path+who(),sha:r.sha,branch:'main'})})
  };
  const downloads={save:async({filename,data})=>{const a=document.createElement('a');a.href=URL.createObjectURL(data);a.download=filename;a.click();setTimeout(()=>URL.revokeObjectURL(a.href),20000)}};
  /* Code that ships with the site is read from data.js, so it also opens without a connection. */
  const get=window.fetch.bind(window);window.fetch=(u,...a)=>u in window.SITE_TEXT?Promise.resolve(new Response(window.SITE_TEXT[u])):get(u,...a);
  window.SITE={repo:REPO,raw:RAW,pages:{},watch,fresh:()=>fresh,isEditor:()=>ok,expired:false,
    name:n=>n===undefined?mem.get('edit-name'):mem.set('edit-name',n.trim().slice(0,40)),
    editLink:()=>location.origin+location.pathname+'#edit='+key,
    leave(){mem.set('edit-key','');location.hash='contents';location.reload()},
    /* Checks a new key before it becomes a link: right kind, right reach, and able to read the content. */
    async check(k){
      if(!/^github_pat_\w{20,}$/.test(k))throw err('kind','זה לא נראה כמו המפתח הנכון. הוא צריך להתחיל ב-github_pat_');
      const h={Authorization:'Bearer '+k,Accept:'application/vnd.github+json'};
      const r=await get('https://api.github.com/user/repos?visibility=private&per_page=1',{headers:h,cache:'no-store'}).catch(()=>{throw fail(0)});
      if(r.status===401)throw err('bad','GitHub לא מכיר את המפתח הזה. העתק אותו שוב.');
      if(r.ok&&(await r.json()).length)throw err('wide','המפתח פותח גם מאגרים פרטיים שלך. מחק אותו ב-GitHub וצור מפתח חדש: ב-Repository access בחר Only select repositories, ורק את gunshot-radar-files.');
      const old=key;key=k;
      try{const p='key-check.txt';let s;try{s=(await call('GET',p)).sha}catch(e){if(e.status!==404)throw e}
        await call('PUT',p,{message:'Edit link created',content:btoa(new Date().toISOString()),branch:'main',...(s?{sha:s}:{})})}
      catch(e){key=old;throw e.status===403||e.status===404||e.status===401?err('perm','למפתח אין הרשאת כתיבה. ב-Permissions צריך Contents: Read and write, ובמאגרים צריך gunshot-radar-files.'):e}
      mem.set('edit-key',k);return location.origin+location.pathname+'#edit='+k}
  };
  const ready=pull();ready.then(pics);
  const parts={db,downloads,user:{can:async()=>{await ready;return ok}},assets:null};
  window.claude={use:async n=>{await ready;return n==='assets'?(ok?assets:null):parts[n]||null}};
  /* Editors see each other's changes when they come back to the page. */
  let seen=Date.now();
  addEventListener('focus',async()=>{if(!ok||Date.now()-seen<20000)return;seen=Date.now();const s=sha;await line.catch(()=>{});try{const r=await call('GET','content.json');if(r.sha!==s){sha=r.sha;D=JSON.parse(from64(r.content)).docs;tell()}pics()}catch{}});
})();
