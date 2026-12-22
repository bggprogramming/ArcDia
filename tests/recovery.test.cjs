// Optional UI integration test. Requires jsdom in your Node environment.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const {JSDOM} = require('jsdom');
const source = fs.readFileSync(path.join(__dirname,'..','Arc-Recovery.html'),'utf8');
const {window:w} = new JSDOM(source, {runScripts:'dangerously'});
const d=w.document, el=id=>d.getElementById(id);
const tab=(id,url,title)=>({id,data:{tab:{savedURL:url,savedTitle:title}}});
const payload={sidebar:{containers:[{},{
  spaces:['A',{id:'A',title:'<script>Oops</script>',newContainerIDs:[{pinned:{}},'root']},
          'B',{id:'B',title:'Other',newContainerIDs:[{unpinned:{}},'second']}],
  items:[{id:'root',data:{list:{}},childrenIds:['root','a','b','e','bad']},
    tab('a','https://example.test/1','First'),
    tab('b','https://example.test/1','<img src=x onerror=alert(1)>'),
    tab('e','https://example.test/?code=123','Skip'),
    tab('bad','data:text/html,no','Bad'),tab('second','https://other.example/','Second')]
}]}};
async function run() {
  assert.equal(d.querySelectorAll('script[src],img,iframe,form,link[href]').length,0);
  assert.match(d.querySelector('[http-equiv="Content-Security-Policy"]').content,/connect-src 'none'/);
  assert(!w.safe('https://example.test/?%74oken=secret'));
  const primary=payload.sidebar.containers[1];
  const temp={spaces:[{id:'temp',title:'Transient',containerIDs:['tempTab']}],
    items:[tab('tempTab','https://transient.example/','Transient')]};
  for (const containers of [[{littleBrowser:{}},temp,{global:{}},primary,{private:{}},temp],
      [primary,{littleBrowser:{}},temp],{global:primary,littleBrowser:temp},{main:primary,incognito:temp}]) {
    const parsed=w.parse({sidebar:{containers}});
    assert.equal(parsed.named,2);assert.equal(parsed.count,3);
    assert(!JSON.stringify(parsed).includes('Transient'));
  }
  assert.throws(()=>w.parse({sidebar:{containers:[{littleBrowser:{}},temp]}}));
  el('demo').click();await Promise.resolve();
  assert.equal(el('summary').textContent,'3 spaces · 10 links');
  assert.equal(el('sample').hidden,false);
  el('reset').click();
  await w.read({text:async()=>'{bad'});
  assert(!el('error').hidden);
  await w.read({text:async()=>JSON.stringify(payload)});
  assert(!el('preview').hidden);
  assert.equal(el('summary').textContent,'2 spaces · 3 links');
  assert.equal(d.querySelectorAll('.row').length,2);
  assert.equal(d.querySelectorAll('img').length,0);
  assert.equal(d.querySelectorAll('script').length,1);
  assert.match(el('notice').textContent,/Skipped 3 /);
  el('search').value='first';el('search').oninput();assert.equal(d.querySelectorAll('.row').length,1);
  assert.equal(el('save').textContent,'Save 3 bookmarks');
  el('none').click();assert(el('save').disabled);assert(el('themes').disabled);
  d.querySelector('input[type=checkbox]').click();
  assert.equal(el('save').textContent,'Save 2 bookmarks');
  let output;
  w.download=(name,body)=>output={name,body};
  el('save').click();assert.equal(output.name,'Arc-Bookmarks.html');
  assert(!output.body.includes('other.example'));assert(!output.body.includes('?code='));
  assert(output.body.includes('&lt;img'));assert(!output.body.includes('<script>'));
  el('themes').click();assert.equal(Object.keys(JSON.parse(output.body)).length,1);
  el('exclude').click();
  assert.equal(el('save').textContent,'Save 1 bookmark');
  assert(d.querySelector('.space input').indeterminate);
  el('save').click(); assert(!output.body.includes('First'));assert(output.body.includes('&lt;img'));
  d.querySelector('.row input').click();assert(!d.querySelector('.space input').indeterminate);
  assert.equal(el('save').textContent,'Save 2 bookmarks');
  el('all').click();d.querySelectorAll('.space button')[1].click();
  assert.equal(el('search').value,'');assert.match(el('rows').textContent,/Second/);
  el('reset').click();assert(el('preview').hidden);assert.equal(el('rows').childElementCount,0);
  const many = payload.sidebar.containers[1];
  for(let i=0;i<1000;i++) {
    const id='n'+i;many.items[0].childrenIds.push(id);
    many.items.push(tab(id,'https://example.test/'+i,'Link '+i));
  }
  await w.read({text:async()=>JSON.stringify(payload)});
  assert.equal(d.querySelectorAll('.row').length,100);
  d.querySelector('#rows button').click();assert.equal(d.querySelectorAll('.row').length,200);
  el('save').click();assert.equal(output.body.match(/<A HREF=/g).length,1003);
  const old= w.read({text:async()=>JSON.stringify(payload)});
  el('reset').click();await old;assert(el('preview').hidden);
  const archived=(id,stamp,url='https://example.test/')=>({archivedAt:stamp,sidebarItem:tab(id,url,'Archived '+id)});
  const data={items:['a',archived('a',0),archived('b',2678400),archived('c',null),
    archived('d',0,'https://example.test/#/login?jwt=private')]};
  await w.read({text:async()=>JSON.stringify(data)});
  assert(el('themes').hidden);
  assert.equal(el('summary').textContent,'3 months · 3 links');
  el('save').click();assert.equal(output.name,'Arc-Archive.html');
  assert.match(output.body,/2001-02/);assert.match(output.body,/2001-01/);assert.match(output.body,/Undated/);
  assert(!output.body.includes('private'));
  el('none').click();el('include').click();assert.equal(el('save').textContent,'Save 1 bookmark');
  el('reset').click();el('demo').click();await Promise.resolve();
  assert(!el('themes').hidden);
  assert.equal(el('save').textContent,'Save 10 bookmarks');
  assert(!w.safe('https://example.test:65536/'));
  console.log('Archive, per-link selection and filtered edits passed.');
  console.log('Offline recovery passed: invalid input, escaping, cycles, selections, reset, filtering, pagination and 1,003 exported links.');
  w.close();
}
run().catch(e=>{console.error(e);process.exitCode=1});
