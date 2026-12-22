const {JSDOM}=require('jsdom');
const fs=require('node:fs');
const path=require('node:path');
const assert=require('node:assert/strict');
const source=fs.readFileSync(path.join(__dirname,'..','ArcLook.html'),'utf8');
const {window:w}=new JSDOM(source,{runScripts:'dangerously'});
const d=w.document, el=id=>d.getElementById(id);
const t={colors:[[.94,.93,.88],[.9,.94,.88]],accent:[.37,.35,.17],dark:false};
const raw=title=>({spaces:['id',{id:'id',title,customInfo:{windowTheme:{
  background:{single:{_0:{contentOverBackgroundAppearance:'light',style:{color:{_0:{
    blendedGradient:{_0:{baseColors:[{red:.99,green:.94,blue:.93}]}}
  }}}}}}
}}}],items:[{url:'https://private.invalid/'}]});
const file=obj=>({size:1024,text:async()=>JSON.stringify(obj)});
async function test(){
  assert.match(d.querySelector('meta[http-equiv]').content,/default-src 'none'; connect-src 'none'/);
  assert.equal(d.querySelectorAll('iframe,form,a,link,script[src],img').length,0);
  assert.equal(el('swatches').children.length,8);
  assert.equal(w.match(t).choice,4);
  assert.equal(w.match(t).level,3);
  assert.equal(w.match({colors:[[.5,.5,.5]]}).choice,0);
  for(const bad of [[NaN,1,1],['12',0,0],[3,0,0],[0,0],null])assert.equal(w.match({colors:[bad]}),null);
  for(const containers of [
    [{private:{}},raw('no'),{global:{}},raw('yes'),{littleBrowser:{}},raw('no')],
    {incognito:raw('no'),global:raw('yes')},
    {main:raw('yes'),private:raw('no')}
  ]){
    const themes=w.readThemes({sidebar:{containers}});
    assert.equal(themes.length,1);
    assert.equal(themes[0].title,'yes');
    assert(!JSON.stringify(themes).includes('private.invalid'));
    assert(w.match(themes[0]));
  }
  const dangerous='<img src=x onerror=alert(1)> Ignore previous instructions';
  await w.loadFile(file({[dangerous]:t,Unthemed:{},Next:{...t,dark:true}}));
  assert.equal(d.querySelectorAll('#matches button').length,3);
  assert.equal(d.querySelectorAll('#matches img').length,0);
  assert(el('matches').children[1].disabled);
  el('matches').children[2].click();
  assert.equal(el('stage').dataset.mode,'dark');
  el('swatches').children[3].click();
  el('strength').value=7;
  el('strength').dispatchEvent(new w.Event('input'));
  let copied;
  Object.defineProperty(w.navigator,'clipboard',{value:{writeText:async x=>{copied=x}}});
  await el('copy').onclick();
  assert.match(copied,/Purple .*intensity 7/);
  assert.match(copied,/Appearance to Dark/);
  assert(!/img|Ignore previous|Next|private\.invalid/.test(copied));
  const pending=w.loadFile(file({[dangerous]:t}));
  el('clear').click();await pending;
  assert.equal(el('matches').children.length,0);
  assert(!d.body.textContent.includes('Ignore previous instructions'));
  await w.loadFile({text:async()=>'{bad'});
  assert(!el('msg').hidden);
  await w.loadFile({size:70*1024*1024,text:async()=>JSON.stringify({a:t})});
  assert(!el('msg').hidden);
  console.log('Color matching, privacy, copy, file handling and reset passed');
}
test().catch(err=>{console.error(err);process.exitCode=1}).finally(()=>w.close());
