#!/usr/bin/env node
/** #879: one shared, non-admin Gitea account/token in one 1Password item. */
import {readFileSync,writeFileSync,appendFileSync} from 'node:fs';
import {execFileSync} from 'node:child_process';
import {randomBytes,createHash} from 'node:crypto';
import {dirname,join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {OnePassword,field,reference,CredentialError} from '../../../../ops/gitea/one-password.mjs';
import {giteaRequest,ORIGIN} from '../../../../ops/gitea/provisioning-http.mjs';
const here=dirname(fileURLToPath(import.meta.url));
const REPO='jeremiealcaraz/mimirelation',ACCOUNT='gitea-workspace';
const SCOPES=['read:repository','read:user','write:issue'];
const REMOTE='/opt/infra/mimirelation-dev/gitea-access.py';
let journal,stage='arguments';
const assert=(ok,code)=>{if(!ok)throw new CredentialError(code);};
function record(event,data={}){appendFileSync(journal,JSON.stringify({at:new Date().toISOString(),event,...data})+'\n');}
function remote(action,bundle){
  stage='jasmine_'+action;record(stage);
  try{return JSON.parse(execFileSync('ssh',['-o','ForwardAgent=no','mimirelation','python3 '+REMOTE+' '+action],{input:bundle?JSON.stringify(bundle):undefined,encoding:'utf8',stdio:['pipe','pipe','pipe'],timeout:60000}));}
  catch{throw new CredentialError('REMOTE_OPERATION_REFUSED_OR_UNCERTAIN');}
}
function bundleFrom(item){
  assert(field(item,'origin')===ORIGIN&&field(item,'account')===ACCOUNT,'OP_WORKSPACE_TARGET_DRIFT');
  assert(JSON.stringify(JSON.parse(field(item,'scopes')))===JSON.stringify(SCOPES),'OP_WORKSPACE_SCOPES_DRIFT');
  const repositories=JSON.parse(field(item,'repositories'));
  assert(Array.isArray(repositories)&&repositories.includes(REPO),'WORKSPACE_REPOSITORY_NOT_DECLARED');
  const token=field(item,'api_token');assert(/^[a-f0-9]{40}$/.test(token),'INVALID_WORKSPACE_TOKEN');
  return {account:ACCOUNT,scopes:SCOPES,api_token:token};
}
async function main(){
  const args=process.argv.slice(2);
  assert(args.length===5&&['--bootstrap','--recover-orphan-token-15','--install','--verify'].includes(args[0])&&args[1]==='--config'&&args[3]==='--journal'&&args[2].startsWith('/')&&args[4].startsWith('/'),'INVALID_ARGS');
  const [mode,,configPath,,journalPath]=args;
  const config=JSON.parse(readFileSync(configPath,'utf8'));
  assert(config.version===2&&config.host_name==='jasmine'&&config.repo===REPO&&config.origin===ORIGIN,'INVALID_SHARED_PILOT_CONFIG');
  reference(config.workspace);
  assert(config.workspace.vault!=='REPLACE','OP_REFERENCES_REQUIRED');
  if(['--bootstrap','--recover-orphan-token-15'].includes(mode))assert(config.workspace.item==='gitea-workspace','SHARED_ITEM_TITLE_REQUIRED');
  const opEnv={...process.env};delete process.env.OP_SERVICE_ACCOUNT_TOKEN;
  assert(!!opEnv.TMUX,'OP_TMUX_REQUIRED');
  const op=new OnePassword({env:opEnv});
  writeFileSync(journalPath,'',{flag:'wx',mode:0o600});journal=journalPath;record('started',{mode});
  function request(options){
    stage=options.method+' '+options.path;record('request',{method:options.method,path:options.path});
    const result=giteaRequest(options);record('response_verified');return result;
  }
  stage='remote_source_pin';record(stage);
  const wanted=createHash('sha256').update(readFileSync(join(here,'gitea-access.py'))).digest('hex');
  let observed;
  try{observed=execFileSync('ssh',['-o','ForwardAgent=no','mimirelation','sha256sum '+REMOTE],{encoding:'utf8',stdio:['pipe','pipe','pipe'],timeout:15000});}catch{throw new CredentialError('REMOTE_SOURCE_CHECK_FAILED');}
  assert(observed.split(/\s+/)[0]===wanted,'HOST_HELPER_SOURCE_DRIFT');
  if(['--bootstrap','--recover-orphan-token-15'].includes(mode)){
    op.absent(config.workspace);
    assert(remote('check').api_configured===false,'UNEXPECTED_JASMINE_STATE');
    // Existing owner authentication is supplied once on stdin. Never create an admin PAT/item.
    stage='owner_authentication';record(stage);
    let owner;try{owner=JSON.parse(readFileSync(0,'utf8'));}catch{throw new CredentialError('OWNER_AUTH_REQUIRED');}
    assert(owner.username==='jeremiealcaraz'&&typeof owner.password==='string'&&owner.password.length>0,'OWNER_AUTH_REQUIRED');
    const ownerRequest=options=>request({...options,basic:{username:owner.username,password:owner.password},otp:owner.otp||undefined});
    const self=ownerRequest({method:'GET',path:'/user'});
    assert(self.login===owner.username&&self.is_admin===true,'OWNER_ADMIN_IDENTITY_REQUIRED');
    if(mode==='--bootstrap'){
      ownerRequest({method:'GET',path:'/users/'+ACCOUNT,expected:[404]});
      const password=randomBytes(48).toString('base64url')+'-Aa1!';
      const user=ownerRequest({method:'POST',path:'/admin/users',expected:[201],data:{username:ACCOUNT,email:ACCOUNT+'@host.tailnet.example',password,must_change_password:false,send_notify:false,restricted:true,visibility:'private'}});
      record('workspace_account_created',{id:user.id});
      assert(user.login===ACCOUNT&&user.is_admin===false&&user.restricted===true,'WORKSPACE_ACCOUNT_RESPONSE_UNCERTAIN');
    }else{
      // Separate owner-approved recovery only for the never-installed token from the refused attempt.
      const user=ownerRequest({method:'GET',path:'/users/'+ACCOUNT});
      assert(user.id===3&&user.login===ACCOUNT&&user.type==='User'&&user.restricted===true&&user.is_admin===false,'RECOVERY_ACCOUNT_DRIFT');
      const tokens=ownerRequest({method:'GET',path:'/users/'+ACCOUNT+'/tokens'});
      assert(Array.isArray(tokens)&&tokens.length===1&&tokens[0].id===15&&tokens[0].name==='gitea-workspace'&&JSON.stringify([...tokens[0].scopes].sort())===JSON.stringify([...SCOPES].sort()),'RECOVERY_TOKEN_DRIFT');
      record('orphan_metadata_verified',{account_id:3,token_id:15});
    }
    // Bot conversion forbids login_name, password and external authentication sources.
    // Apply restrictions before issuing a token so a refusal cannot strand its secret.
    const updated=ownerRequest({method:'PATCH',path:'/admin/users/'+ACCOUNT,data:{source_id:0,type:'Bot',admin:false,restricted:true,max_repo_creation:0,allow_create_organization:false,allow_git_hook:false,allow_import_local:false},expected:[200]});
    assert(updated.restricted===true&&updated.is_admin===false&&updated.type==='Bot','WORKSPACE_ACCOUNT_RESTRICTIONS_UNCERTAIN');
    if(mode==='--recover-orphan-token-15'){
      ownerRequest({method:'DELETE',path:'/users/'+ACCOUNT+'/tokens/15',expected:[204]});
      record('orphan_token_revoked',{id:15});
      assert(ownerRequest({method:'GET',path:'/users/'+ACCOUNT+'/tokens'}).length===0,'RECOVERY_TOKEN_DELETE_UNCERTAIN');
    }
    const issued=ownerRequest({method:'POST',path:'/users/'+ACCOUNT+'/tokens',data:{name:'gitea-workspace',scopes:SCOPES},expected:[201]});
    record('workspace_token_created',{id:issued.id});assert(/^[a-f0-9]{40}$/.test(issued.sha1),'WORKSPACE_TOKEN_RESPONSE_UNCERTAIN');
    assert(JSON.stringify([...issued.scopes].sort())===JSON.stringify([...SCOPES].sort()),'WORKSPACE_TOKEN_SCOPES_UNCERTAIN');
    stage='op_store_workspace';record(stage);
    const stored=op.create(config.workspace,{api_token:issued.sha1,account:ACCOUNT,origin:ORIGIN,repositories:JSON.stringify([REPO]),scopes:JSON.stringify(SCOPES)},{url:ORIGIN,notes:'Shared non-admin Gitea Bot API credentials. All consuming hosts share the account repository permissions. Bot has no password authentication; token recovery/rotation uses existing owner administration. No new admin token or host-specific token.'});
    record('workspace_item_verified',stored);
    ownerRequest({method:'PUT',path:'/repos/'+REPO+'/collaborators/'+ACCOUNT,data:{permission:'write'},expected:[204]});
    config.workspace={...config.workspace,item:stored.id};
  }
  stage='op_read_workspace';record(stage);
  const source=op.get(config.workspace),bundle=bundleFrom(source);
  if(mode!=='--verify'){
    assert(remote('check').api_configured===false,'API_ALREADY_INSTALLED_REFUSED');
    remote('install',bundle);
  }
  record('source_match',remote('verify',bundle));
  record('api_checks',remote('check-api-read'));
  const result=remote('check');assert(result.git_read_without_agent===true&&result.api_configured===true&&result.private_files===true,'HOST_POSTFLIGHT_FAILED');
  record('verified',{item_id:source.id,...result});
  console.log(JSON.stringify({outcome:'verified',mode,host:'jasmine',account:ACCOUNT,item_id:source.id,journal}));
}
main().catch(e=>{
  const code=e instanceof CredentialError?e.code:'PROVISIONING_REFUSED';
  if(journal)record('stopped',{stage,code});
  console.error(JSON.stringify({outcome:'stopped',stage,code,warning:'No automatic replay. Reconcile journal, exact 1Password item and Gitea state before any new mutation.'}));process.exitCode=1;
});
