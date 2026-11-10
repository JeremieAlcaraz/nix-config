#!/usr/bin/env node
import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtempSync,readFileSync,writeFileSync,mkdirSync,copyFileSync,chmodSync,symlinkSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join,resolve} from 'node:path';
import {spawnSync} from 'node:child_process';
import {createHash} from 'node:crypto';
import {OnePassword,field} from '../../ops/gitea/one-password.mjs';
import {giteaRequest} from '../../ops/gitea/provisioning-http.mjs';
const ref={vault:'Fixture',item:'gitea-workspace'};
const values={api_token:'synthetic-token',ssh_private_key:'synthetic-private-key\n',repo:'owner/fixture'};
const item={id:'fixture-id',title:ref.item,fields:Object.entries(values).map(([label,value])=>({label,value}))};

test('refuse op outside tmux before spawning a process',()=>{
  const op=new OnePassword({env:{},run:()=>assert.fail('unexpected child')});
  assert.throws(()=>op.get(ref),{code:'OP_TMUX_REQUIRED'});
});
test('exact fields reject duplicates and missing secrets',()=>{
  assert.equal(field(item,'api_token'),values.api_token);
  assert.throws(()=>field({...item,fields:[...item.fields,item.fields[0]]},'api_token'),{code:'MISSING_OR_AMBIGUOUS_OP_FIELD'});
  assert.throws(()=>field(item,'password'),{code:'MISSING_OR_AMBIGUOUS_OP_FIELD'});
});
test('create through stdin, read by immutable ID, never list or put secrets in argv',()=>{
  const calls=[];let stored;
  const op=new OnePassword({env:{TMUX:'fixture'},run:(bin,args,options)=>{
    calls.push({bin,args});assert.equal(args.includes('list'),false);
    for(const value of Object.values(values))assert.equal(args.join(' ').includes(value),false);
    assert.ok(args.includes('my.1password.eu'));assert.ok(args.includes('Fixture'));
    if(args[1]==='create'){
      assert.equal(args[args.indexOf('--template')+1],'/dev/stdin');
      assert.equal(args.includes('--category'),false);
      const document=JSON.parse(options.input);
      assert.equal(document.fields.find(f=>f.label==='ssh_private_key').type,'CONCEALED');
      stored={...document,id:'fixture-id'};return JSON.stringify(stored);
    }
    if(!stored)throw {stderr:'This name isn\'t an item in the Fixture vault.'};
    assert.ok(args.includes('fixture-id'));return JSON.stringify(stored);
  }});
  assert.deepEqual(op.create(ref,values,{url:'https://example.invalid'}),{id:'fixture-id',vault:'Fixture',title:ref.item});
  assert.equal(calls.filter(c=>c.args[1]==='create').length,1);
});
test('existing item and authentication failure never create an item or reveal errors',()=>{
  let calls=0;
  const existing=new OnePassword({env:{TMUX:'fixture'},run:()=>{calls++;return JSON.stringify(item);}});
  assert.throws(()=>existing.create(ref,values,{url:'https://example.invalid'}),{code:'OP_ITEM_ALREADY_EXISTS'});assert.equal(calls,1);
  const failed=new OnePassword({env:{TMUX:'fixture'},run:()=>{throw {stderr:'authorization denied synthetic-private-key',stdout:'synthetic-token'};}});
  assert.throws(()=>failed.create(ref,values,{url:'https://example.invalid'}),e=>e.code==='OP_COMMAND_FAILED'&&!e.message.includes('synthetic'));
});
test('partial write error is never retried or mistaken for item absence',()=>{
  let creates=0;
  const op=new OnePassword({env:{TMUX:'fixture'},run:(_bin,args)=>{
    if(args[1]==='get')throw {stderr:'name isn\'t an item in the Fixture vault.'};
    creates++;throw {stderr:'network disconnected'};
  }});
  assert.throws(()=>op.create(ref,values,{url:'https://example.invalid'}),{code:'OP_COMMAND_FAILED'});
  assert.equal(creates,1);
});
test('BasicAuth and payload use curl stdin with fixed HTTPS and no user curlrc',()=>{
  const basic={username:'fixture',password:'synthetic-password'};
  const result=giteaRequest({method:'POST',path:'/users/fixture/tokens',basic,data:{name:'fixture'},expected:[201]},(bin,args,options)=>{
    assert.equal(bin,'curl');assert.deepEqual(args,['--disable','--config','-']);
    assert.ok(options.input.includes(Buffer.from('fixture:synthetic-password').toString('base64')));
    assert.ok(options.input.includes('proto = "=https"'));assert.equal(options.input.includes('location'),false);
    return '{"id":1}\n201';
  });
  assert.deepEqual(result,{id:1});
});
test('API refusal exposes only a fixed status, transport uncertainty is never retried',()=>{
  let calls=0;
  assert.throws(()=>giteaRequest({method:'GET',path:'/user',token:'synthetic'},()=>{calls++;return '{"message":"secret-error"}\n403';}),e=>e.code==='API_HTTP_403'&&!e.message.includes('secret'));
  assert.equal(calls,1);
  assert.throws(()=>giteaRequest({method:'GET',path:'/user',token:'synthetic'},()=>{throw Error('secret-error');}),{code:'API_TRANSPORT_UNCERTAIN'});
  assert.throws(()=>giteaRequest({method:'GET',path:'/user\nother',token:'synthetic'},()=>assert.fail('unexpected request')),{code:'INVALID_API_REQUEST'});
});

for(const scenario of [
  {name:'one shared token/item, reread and reusable installation'},
  {name:'storage failure stops before grant/install, no journal replay',failStore:true},
  {name:'Bot restriction refusal creates no token',failPatch:true},
  {name:'explicit recovery replaces only the orphan token',recovery:true},
  {name:'recovery refuses changed token metadata before mutation',recovery:true,recoveryDrift:true},
])test('pilot integration: '+scenario.name,()=>{
  const {failStore=false,failPatch=false,recovery=false,recoveryDrift=false}=scenario;
  const stopped=failStore||failPatch||recoveryDrift;
  const root=resolve(import.meta.dirname,'../..'),folder=mkdtempSync(join(tmpdir(),'gitea-op-fixture-'));
  try{
    const bin=join(folder,'bin');mkdirSync(bin);
    const fake=join(folder,'command.mjs');copyFileSync(join(import.meta.dirname,'fixtures/gitea-op-command.mjs'),fake);chmodSync(fake,0o700);
    for(const name of ['op','curl','ssh'])symlinkSync(fake,join(bin,name));
    const statePath=join(folder,'state.json'),journal=join(folder,'journal.jsonl'),config=join(folder,'config.json');
    const state={failStore,failPatch,recovery,recoveryDrift,calls:[],requests:[],helperHash:createHash('sha256').update(readFileSync(join(root,'hosts/jasmine/services/mimirelation-dev/gitea-access.py'))).digest('hex'),items:{}};
    writeFileSync(statePath,JSON.stringify(state));
    writeFileSync(config,JSON.stringify({version:2,host_name:'jasmine',repo:'jeremiealcaraz/mimirelation',origin:'https://host.tailnet.example',workspace:{vault:'Fixture',item:'gitea-workspace'}}));
    const args=[join(root,'hosts/jasmine/services/mimirelation-dev/gitea-access-op.mjs'),recovery?'--recover-orphan-token-15':'--bootstrap','--config',config,'--journal',journal];
    const env={...process.env,PATH:bin+':'+process.env.PATH,TMUX:'hermetic-fixture',GITEA_OP_FIXTURE_STATE:statePath};
    const result=spawnSync(process.execPath,args,{env,input:JSON.stringify({username:'jeremiealcaraz',password:'synthetic-owner-password'}),encoding:'utf8',timeout:30000});
    const actual=JSON.parse(readFileSync(statePath,'utf8'));
    assert.equal(!!actual.createdAccount,!recovery,result.stderr);assert.equal(!!actual.createdToken,!(failPatch||recoveryDrift),result.stderr);
    assert.equal(result.status,stopped?1:0,result.stderr);
    assert.equal(!!actual.installed,!stopped);assert.equal(!!actual.collaborator,!stopped);
    if(recovery)assert.equal(!!actual.orphanRevoked,!recoveryDrift);
    if(recoveryDrift)assert.ok(actual.requests.every(r=>r.method==='GET'));
    if(failPatch)assert.equal(actual.calls.some(c=>c.bin==='op'&&c.args[1]==='create'),false);
    for(const call of actual.calls)assert.equal(JSON.stringify(call.args).includes('a'.repeat(40)),false);
    assert.equal((result.stdout+result.stderr+readFileSync(journal,'utf8')).includes('b'.repeat(40)),false);
    if(stopped){
      if(failStore)assert.equal(JSON.parse(result.stderr).stage,'op_store_workspace');
      const receipt=readFileSync(journal,'utf8'),snapshot=readFileSync(statePath,'utf8');
      assert.equal(spawnSync(process.execPath,args,{env,encoding:'utf8',timeout:10000}).status,1);
      assert.equal(readFileSync(journal,'utf8'),receipt);assert.equal(readFileSync(statePath,'utf8'),snapshot);
    }else{
      const stored=actual.items['gitea-workspace'];
      assert.ok(stored);assert.equal(Object.keys(actual.items).length,1);
      assert.ok(actual.calls.some(c=>c.bin==='op'&&c.args.includes(stored.id)));
      assert.equal(stored.fields.some(f=>f.label==='password'),false);
      assert.equal(actual.requests.filter(r=>r.endpoint.endsWith('/tokens')&&r.method==='POST').length,1);
      assert.equal(actual.requests.find(r=>r.endpoint.endsWith('/tokens')&&r.method==='POST').endpoint,'/users/gitea-workspace/tokens');
      actual.installed=false;writeFileSync(statePath,JSON.stringify(actual));
      const install=[args[0],'--install','--config',config,'--journal',join(folder,'install.jsonl')];
      const installed=spawnSync(process.execPath,install,{env,encoding:'utf8',timeout:15000});
      assert.equal(installed.status,0,installed.stderr);
      const after=JSON.parse(readFileSync(statePath,'utf8'));
      assert.equal(after.installed,true);assert.equal(after.requests.length,actual.requests.length);
      assert.equal(after.calls.filter(c=>c.bin==='op'&&c.args[1]==='create').length,1);
    }
  }finally{rmSync(folder,{recursive:true,force:true});}
});
