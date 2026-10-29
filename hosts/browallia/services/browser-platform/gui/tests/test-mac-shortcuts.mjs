// Execute the installed Keyboard class, isolated from DOM and network dependencies.
// Usage: node test-mac-shortcuts.mjs ORIGINAL_BUNDLE PATCHED_BUNDLE
import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';
const [originalPath,patchedPath]=process.argv.slice(2);
if(!originalPath||!patchedPath)throw new Error('Expected original and patched KasmVNC bundles');
function keyboard(path,mac=true,translate=true){
 const source=fs.readFileSync(path,'utf8');
 const start=source.indexOf('class xA{');
 const end=source.indexOf('const Rc=',start);
 assert(start>=0&&end>start);
 const O={XK_Control_L:65507,XK_Alt_L:65513,XK_Alt_R:65514,XK_Super_L:65515,XK_Super_R:65516,XK_Mode_switch:65406,XK_ISO_Level3_Shift:65027,XK_Caps_Lock:65509};
 const keys={MetaLeft:65515,MetaRight:65516,ControlLeft:65507,ControlRight:65508,ShiftLeft:65505,AltLeft:65513,AltRight:65514};
 const context=vm.createContext({O,j(){},Be(){},en(e){e.preventDefault();e.stopPropagation()},Xr:()=>mac,ti:()=>false,an:()=>false,Tn:e=>e.code,mA:e=>keys[e.code]??e.key.codePointAt(0),Rn:{lookup:n=>n},requestAnimationFrame(){},setTimeout,clearTimeout});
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
console.log('PASS: upstream defect reproduced; 12 Mac shortcut sequences corrected; Ctrl, Shift, Alt, Linux Meta and disabled translation preserved.');
