const {JSDOM}=require("jsdom");
const fs=require("node:fs");
const path=require("node:path");
const assert=require("node:assert/strict");
const html=fs.readFileSync(path.join(__dirname,"..","ArcView.html"),"utf8");
const local=new JSDOM(html,{runScripts:"dangerously"});
const win=local.window;
const code=win.document.querySelector("#value").value;
assert(code.startsWith("javascript:"));
assert.equal(win.document.querySelectorAll("img,script[src],iframe,form,link,a").length,0);
assert.match(win.document.querySelector("meta[http-equiv]").content,/connect-src 'none'/);
const body=decodeURIComponent(code.slice(11));
assert(!/fetch\(|XMLHttpRequest|sendBeacon|localStorage|\.cookie|innerHTML|eval\(|import\(/.test(body));
async function simulate({gap=359,url="https://example.invalid/",fail=false,offset=gap,allowed=true}={}){
  const {window:w}=new JSDOM("<title>Example</title>",{url,runScripts:"outside-only"});
  const d=w.document,root=d.documentElement;
  let calls=0;
  w.outerWidth=1728;w.innerWidth=1728-gap;w.alert=()=>{};
  d.fullscreenEnabled=allowed;
  root.getBoundingClientRect=()=>({left:offset});
  d.exitFullscreen=async()=>{
    d.fullscreenElement=null;d.dispatchEvent(new w.Event("fullscreenchange"));
  };
  root.requestFullscreen=async()=>{
    calls++;
    if(fail)throw Error("denied");
    d.fullscreenElement=root;d.dispatchEvent(new w.Event("fullscreenchange"));
  };
  w.eval(body);
  await Promise.resolve();
  const canRun=allowed&&url.startsWith("https:")&&gap>=180&&gap<=480;
  assert.equal(calls,Number(canRun));
  if(canRun&&!fail&&offset===gap){
    assert.equal(d.title,"[Arc View] Example");
    assert(d.querySelector("style").textContent.includes("margin-left:"+gap+"px"));
    await d.exitFullscreen();
  }
  assert.equal(d.title,"Example");
  assert(!d.fullscreenElement);
  assert(!d.querySelector("style"));
  w.close();
}
(async()=>{
  win.document.querySelector("#copy").click();
  assert(!win.document.querySelector("#value").hidden);
  let copied;
  Object.defineProperty(win.navigator,"clipboard",{value:{writeText:async value=>{copied=value}}});
  win.document.querySelector("#copy").click();
  assert.equal(copied,code);
  for (const opt of [{},{gap:90},{gap:500},{allowed:false},{offset:0},{fail:true},{url:"file:///tmp/example"}]) await simulate(opt);
  local.window.close();
  console.log("Arc View copy, layout, unsupported pages, denial, fallback and exit checks passed");
})().catch(e=>{console.error(e);process.exitCode=1});
