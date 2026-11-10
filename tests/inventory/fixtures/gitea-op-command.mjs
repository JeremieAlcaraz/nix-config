#!/usr/bin/env node
/** Hermetic fake executables for provisioning tests; synthetic data only. */
import {readFileSync,writeFileSync} from 'node:fs';
import {basename} from 'node:path';
const path=process.env.GITEA_OP_FIXTURE_STATE;
const state=JSON.parse(readFileSync(path,'utf8'));
const bin=basename(process.argv[1]),args=process.argv.slice(2);
state.calls.push({bin,args});
const save=()=>writeFileSync(path,JSON.stringify(state));
const output=value=>{save();process.stdout.write(typeof value==='string'?value:JSON.stringify(value));};
const error=message=>{save();process.stderr.write(message);process.exit(1);};
const input=()=>readFileSync(0,'utf8');
if(bin==='op'){
  if(args[1]==='get'){
    const found=Object.values(state.items).find(x=>x.id===args[2]||x.title===args[2]);
    if(!found)error("name isn't an item in the Fixture vault.");
    output(found);
  }else if(args[1]==='create'){
    if(state.failStore)error('fixture storage unavailable');
    const item={...JSON.parse(input()),id:'fixture-created'};
    state.items[item.title]=item;output(item);
  }else error('unhandled op command');
}else if(bin==='curl'){
  const config=input().split('\n');
  const line=name=>JSON.parse(config.find(s=>s.startsWith(name+' = ')).slice(name.length+3));
  const method=line('request'),url=new URL(line('url')),endpoint=url.pathname.replace('/api/v1','');
  state.requests.push({method,endpoint});
  let status=200,body={};
  if(endpoint==='/user')body={login:'jeremiealcaraz',is_admin:true};
  else if(endpoint==='/admin/users'&&method==='GET')body=[];
  else if(endpoint==='/users/gitea-workspace'&&method==='GET'){
    if(state.recovery)body={id:3,login:'gitea-workspace',type:'User',restricted:true,is_admin:false};else status=404;
  }
  else if(endpoint==='/repos/jeremiealcaraz/mimirelation/keys')body=[{read_only:false,key:'ssh-ed25519 synthetic-public'}];
  else if(endpoint==='/admin/users'&&method==='POST'){
    state.createdAccount=true;status=201;body={id:99,login:'gitea-workspace',is_admin:false,restricted:true};
  }else if(endpoint==='/admin/users/gitea-workspace'&&method==='PATCH'){
    const update=JSON.parse(line('data'));
    if(state.failPatch||update.login_name||update.password||update.source_id!==0){status=400;body={message:'a bot account cannot have a password or authentication source'};}
    else body={is_admin:false,restricted:true,type:'Bot'};
  }else if(endpoint==='/users/gitea-workspace/tokens'&&method==='GET')body=state.orphanRevoked?[]:[{id:state.recoveryDrift?16:15,name:'gitea-workspace',scopes:['write:issue','read:user','read:repository']}];
  else if(endpoint==='/users/gitea-workspace/tokens/15'&&method==='DELETE'){
    if(!state.recovery||state.recoveryDrift)error('unexpected token revocation');
    state.orphanRevoked=true;status=204;body=null;
  }else if(endpoint==='/users/gitea-workspace/tokens'&&method==='POST'){
    if(!config.some(s=>s.includes(Buffer.from('jeremiealcaraz:synthetic-owner-password').toString('base64'))))error('token creation requires existing owner administration');
    state.createdToken=true;status=201;body={id:100,sha1:'b'.repeat(40),scopes:['write:issue','read:user','read:repository']};
  }else if(endpoint.endsWith('/collaborators/gitea-workspace')&&method==='PUT'){state.collaborator=true;status=204;body=null;}
  else error('unhandled fixture HTTP route');
  output((body?JSON.stringify(body):'')+'\n'+status);
}else if(bin==='ssh'){
  const command=args.at(-1);
  if(command.startsWith('sha256sum '))output(state.helperHash+'  helper\n');
  else if(command.endsWith(' check'))output({git_read_without_agent:true,private_files:true,api_configured:!!state.installed});
  else if(command.endsWith(' export'))output({public_key:'ssh-ed25519 synthetic-public\n',private_key:'synthetic-private\n'});
  else if(command.endsWith(' install')){
    const bundle=JSON.parse(input());
    if(bundle.api_token!=='b'.repeat(40)||JSON.stringify(bundle).includes('synthetic-owner-password')||bundle.password)error('owner/password credential leaked to host');
    state.installed=true;output({installed:true});
  }else if(command.endsWith(' verify')){input();output({credential_matches_source:true});}
  else if(command.endsWith(' check-api-read'))output({api_from_jasmine:true,non_admin:true,repository_write_scope_denied:null});
  else error('unhandled fixture ssh command');
}else error('unhandled fixture binary');
