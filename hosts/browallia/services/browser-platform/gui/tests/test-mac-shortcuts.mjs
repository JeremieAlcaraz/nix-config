// Execute the installed Keyboard class, isolated from DOM and network dependencies.
// Usage: node test-mac-shortcuts.mjs ORIGINAL_BUNDLE PATCHED_BUNDLE
import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';
const [originalPath,patchedPath]=process.argv.slice(2);
if(!originalPath||!patchedPath)throw new Error('Expected original and patched KasmVNC bundles');
function keyboard(path,mac=true,translate=true,frames=null){
 const source=fs.readFileSync(path,'utf8');
 const start=source.indexOf('class xA{');
 const end=source.indexOf('const Rc=',start);
 assert(start>=0&&end>start);
 const O={XK_Control_L:65507,XK_Alt_L:65513,XK_Alt_R:65514,XK_Super_L:65515,XK_Super_R:65516,XK_Mode_switch:65406,XK_ISO_Level3_Shift:65027,XK_Caps_Lock:65509};
 const keys={MetaLeft:65515,MetaRight:65516,ControlLeft:65507,ControlRight:65508,ShiftLeft:65505,AltLeft:65513,AltRight:65514};
 const context=vm.createContext({O,bA:16,performance:{now:()=>frames?.now??0},j(){},Be(){},en(e){e.preventDefault();e.stopPropagation()},Xr:()=>mac,ti:()=>false,an:()=>false,Tn:e=>e.code,mA:e=>keys[e.code]??e.key.codePointAt(0),Rn:{lookup:n=>n},requestAnimationFrame(cb){frames?.push(cb)},setTimeout,clearTimeout});
 const Keyboard=vm.runInContext(source.slice(start,end)+';xA',context);
 const instance=new Keyboard({}, {value:''});instance.translateShortcuts=translate;
 return instance;
}
function event(code,mods={}){
 const names={MetaLeft:'Meta',MetaRight:'Meta',ControlLeft:'Control',ShiftLeft:'Shift',AltLeft:'Alt',AltRight:'Alt'};
 return {code,key:names[code]??code.replace('Key','').toLowerCase(),keyCode:0,ctrlKey:false,altKey:false,metaKey:false,shiftKey:false,...mods,preventDefault(){},stopPropagation(){}};
}
function run(path,steps,{mac=true,translate=true}={}){
 const kb=keyboard(path,mac,translate);
 for(const [kind,code,mods] of steps)kb[kind==='down'?'_handleKeyDown':'_handleKeyUp'](event(code,mods));
 return {events:JSON.parse(JSON.stringify(kb._rfbKeyQueue)),held:JSON.parse(JSON.stringify(kb._keyDownList))};
}
const cmd=(key='KeyV',side='MetaLeft',keyup=true)=>[
 ['down',side,{metaKey:true}],['down',key,{metaKey:true}],
 ...(keyup?[['up',key,{metaKey:true}]]:[]),['up',side,{}],
];
const before=run(originalPath,cmd());
assert.equal(before.held.ControlLeft,65507,'Reproduce upstream synthetic Ctrl remaining held');
assert(before.events.some(e=>e.keysym===65513),'Reproduce upstream Command transmitted as Alt');
for(const side of ['MetaLeft','MetaRight'])for(const key of ['KeyV','KeyC','KeyA'])for(const keyup of [false,true]){
 const after=run(patchedPath,cmd(key,side,keyup));
 assert.deepEqual(after.held,{},`${side}+${key}: release all synthetic keys even without macOS letter keyup`);
 assert.deepEqual(after.events,[
  {keysym:65507,code:'ControlLeft',down:true},
  {keysym:key.slice(-1).toLowerCase().codePointAt(0),code:key,down:true},
  {keysym:key.slice(-1).toLowerCase().codePointAt(0),code:key,down:false},
  {keysym:65507,code:'ControlLeft',down:false},
 ]);
}
const ctrl=[['down','ControlLeft',{ctrlKey:true}],['down','KeyV',{ctrlKey:true}],['up','KeyV',{ctrlKey:true}],['up','ControlLeft',{}]];
assert.deepEqual(run(patchedPath,ctrl),run(originalPath,ctrl),'Physical Ctrl+V must remain unchanged');
assert.deepEqual(run(patchedPath,cmd(),{mac:false}),run(originalPath,cmd(),{mac:false}),'Linux Meta remains unchanged');
assert.deepEqual(run(patchedPath,cmd(),{translate:false}),run(originalPath,cmd(),{translate:false}),'Disabled translation remains unchanged');
const shifted=[['down','ShiftLeft',{shiftKey:true}],['down','MetaLeft',{shiftKey:true,metaKey:true}],['down','KeyV',{shiftKey:true,metaKey:true}],['up','MetaLeft',{shiftKey:true}]];
const afterShift=run(patchedPath,shifted);
assert.deepEqual(afterShift.held,{ShiftLeft:65505},'Keep real Shift held while releasing synthetic shortcut');
const alt=[['down','AltLeft',{altKey:true}],['down','MetaLeft',{altKey:true,metaKey:true}],['down','KeyV',{altKey:true,metaKey:true}],['up','KeyV',{altKey:true,metaKey:true}],['up','MetaLeft',{altKey:true}],['up','AltLeft',{}]];
assert.deepEqual(run(patchedPath,alt),run(originalPath,alt),'Command+Alt combination remains unchanged');
const heldControl=[['down','ControlLeft',{ctrlKey:true}],['down','MetaLeft',{ctrlKey:true,metaKey:true}],['down','KeyV',{ctrlKey:true,metaKey:true}],['up','KeyV',{ctrlKey:true,metaKey:true}],['up','MetaLeft',{ctrlKey:true}]];
assert.deepEqual(run(patchedPath,heldControl),run(originalPath,heldControl),'Real Ctrl must not be released by translation');
function transmit(path,steps){
 const frames=[],sent=[],accepted=[],rejected=[];
 const kb=keyboard(path,true,true,frames);
 let now=0,lastAccepted=-Infinity;
 kb.onkeyevent=(keysym,code,down)=>{
  const e={keysym,code,down,time:now};sent.push(e);
  // KasmVNC v1.5.0 VNCSConnectionST::keyEvent, configured rate 200.
  if(down&&now-lastAccepted<5){rejected.push(e);return}
  lastAccepted=now;accepted.push(e);
 };
 for(const [kind,code,mods]of steps)kb[kind==='down'?'_handleKeyDown':'_handleKeyUp'](event(code,mods));
 for(let n=0;frames.length&&n<100;n++){
  now+=17;frames.now=now;const callbacks=frames.splice(0);for(const cb of callbacks)cb(now);
 }
 assert.equal(frames.length,0,'Sender must drain and stop');
 return {sent,accepted,rejected,kb};
}
assert(transmit(originalPath,ctrl).rejected.some(e=>e.code==='KeyV'),'Reproduce frame burst losing V under the real server limiter');
for(const steps of [ctrl,cmd()]){
 const paced=transmit(patchedPath,steps);
 assert.deepEqual(paced.rejected,[],'Server limiter must accept the complete shortcut');
 assert.deepEqual(paced.accepted.map(({time,...e})=>e),run(patchedPath,steps).events);
 for(let i=1;i<paced.sent.length;i++)assert(paced.sent[i].time-paced.sent[i-1].time>16,'Do not drain multiple events in one frame');
 assert.equal(paced.kb._rfbKeySendScheduled,false,'Stop the single sender when idle');
}
console.log('PASS: upstream defect reproduced; 12 Mac shortcut sequences corrected; Ctrl, Shift, Alt, Linux Meta and disabled translation preserved.');
console.log('PASS: server rate limiter reproduces dropped V before pacing; paced Ctrl+V and Command+V retain every event.');

// Exercise the real RFB clipboard/key methods together with the real Keyboard
// scheduler. A deferred OS read and deferred MIME conversion must both finish
// before V is sent; key releases must stay behind that asynchronous barrier.
const patchedSource=fs.readFileSync(patchedPath,'utf8');
function method(start,end){
 const a=patchedSource.indexOf(start),b=patchedSource.indexOf(end,a);
 assert(a>=0&&b>a);return patchedSource.slice(a,b);
}
const clipboardMethod=method('checkLocalClipboard(','clipboardPasteFrom(e){');
const keyMethod=method('_handleKeyEvent(e,t,r){','_handleMouseOut(e){');
function deferred(){let resolve,reject;const promise=new Promise((ok,no)=>{resolve=ok;reject=no});return {promise,resolve,reject}}
const settle=async()=>{for(let i=0;i<20;i++)await Promise.resolve()};
for(const binary of [true,false]){
 const frames=[],wire=[],reads=[],uploads=[];
 let readGate=deferred(),uploadGate=deferred();
 const context=vm.createContext({Promise,j(){},navigator:{clipboard:{
  read(){reads.push('binary');return readGate.promise},
  readText(){reads.push('text');return readGate.promise},
 }}});
 const RFB=vm.runInContext(`class RFB{${clipboardMethod}${keyMethod}};RFB`,context);
 const r=new RFB(),kb=keyboard(patchedPath,true,true,frames);
 Object.assign(r,{clipboardUp:true,clipboardSeamless:true,clipboardBinary:binary,_resendClipboardNextUserDrivenEvent:false,
  sendKey(key,code,down){wire.push({code,down})},
  async clipboardPasteDataFrom(value){uploads.push(value);await uploadGate.promise},
  clipboardPasteFrom(value){uploads.push(value)},
 });
 kb.onkeyevent=r._handleKeyEvent.bind(r);
 const tick=async()=>{frames.now=(frames.now??0)+17;const callbacks=frames.splice(0);for(const cb of callbacks)cb(frames.now);await settle()};
 const enqueue=()=>{for(const [kind,code,mods]of cmd())kb[kind==='down'?'_handleKeyDown':'_handleKeyUp'](event(code,mods))};
 enqueue();await tick();await tick();
 assert.equal(reads.length,1,'Paste must force an OS read even without a new focus or mouse click');
 assert.equal(r.checkLocalClipboard(true),r._clipboardSyncPromise,'A click and paste must share the in-flight read');
 assert.equal(reads.length,1,'Do not race duplicate clipboard reads');
 assert.deepEqual(wire,[{code:'ControlLeft',down:true}],'Do not emit V before OS read finishes');
 assert.equal(kb._rfbKeyQueue.length,2,'Keep V-up and Control-up queued behind read');
 readGate.resolve('known-test-marker');await settle();
 assert.deepEqual(uploads,['known-test-marker']);
 if(binary){
  assert.equal(wire.length,1,'Await asynchronous MIME conversion/upload too');
  uploadGate.resolve();await settle();
 }
 assert.deepEqual(wire.slice(-1),[{code:'KeyV',down:true}]);
 await tick();await tick();
 assert.deepEqual(wire,[{code:'ControlLeft',down:true},{code:'KeyV',down:true},{code:'KeyV',down:false},{code:'ControlLeft',down:false}]);
 assert.equal(kb._rfbKeySendScheduled,false);
 assert.equal(Object.keys(kb._keyDownList).length,0);
 // Raycast can change the clipboard without a click or focus notification.
 readGate=deferred();uploadGate=deferred();enqueue();await tick();await tick();
 assert.equal(reads.length,2,'Every new paste must refresh the clipboard');
 readGate.reject(new Error('permission denied'));await settle();await tick();await tick();
 assert.equal(kb._rfbKeySendScheduled,false,'A rejected clipboard read must not stick the keyboard');
 assert.equal(r._resendClipboardNextUserDrivenEvent,true,'Failed reads must remain retryable');
 context.navigator.clipboard[binary?'read':'readText']=()=>{reads.push('sync-failure');throw new Error('API unavailable')};
 enqueue();await tick();await tick();await settle();await tick();await tick();
 assert.equal(r._clipboardSyncPromise,null,'Synchronous API failures must not leave a cached resolved promise');
 assert.equal(kb._rfbKeySendScheduled,false);
 r.clipboardUp=false;enqueue();for(let i=0;i<4;i++)await tick();
 assert.equal(reads.length,3,'Disabled clipboard upload must not read the OS clipboard');
}
console.log('PASS: paste refreshes OS clipboard without a click; async read/upload precedes V and releases; failed reads recover; clipboard opt-out preserved.');
