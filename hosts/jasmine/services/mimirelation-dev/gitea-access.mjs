#!/usr/bin/env node
/** Historical Git/SOPS pilot. API provisioning now uses gitea-access-op.mjs. */
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync,existsSync,mkdirSync,appendFileSync,renameSync,unlinkSync} from 'node:fs';
import {homedir} from 'node:os';
import {dirname,join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {createHash} from 'node:crypto';

const here=dirname(fileURLToPath(import.meta.url));
const origin='https://host.tailnet.example', repo='jeremiealcaraz/mimirelation';
const account='gitea-workspace', scopes=['read:repository','read:user','write:issue'];
const remoteScript='/opt/infra/mimirelation-dev/gitea-access.py';
const backup=join(here,'secrets/mimirelation-dev.yaml');
const env={...process.env,SOPS_AGE_KEY_FILE:join(homedir(),'.config/sops/age/key.txt')};
const run=(bin,args,input)=>execFileSync(bin,args,{input,encoding:'utf8',stdio:['pipe','pipe','pipe']});
const ssh=(command,input)=>run('ssh',['-o','ForwardAgent=no','mimirelation',command],input);
const remote=(action,input)=>JSON.parse(ssh('python3 '+remoteScript+' '+action,input===undefined?undefined:JSON.stringify(input)));
let stage='validate', journal;
function record(event,data={}){appendFileSync(journal,JSON.stringify({at:new Date().toISOString(),event,...data})+'\n');}
function assert(value,code){if(!value)throw Error(code);}
const decrypt=()=>JSON.parse(execFileSync('sops',['--decrypt','--output-type','json',backup],{env,encoding:'utf8',stdio:['pipe','pipe','pipe']}));
function encrypt(bundle,replace=false){
  const candidate=backup+'.candidate';assert(!existsSync(candidate),'CANDIDATE_EXISTS');
  mkdirSync(dirname(backup),{recursive:true});
  const encrypted=execFileSync('sops',['--config',join(here,'../../../../.sops.yaml'),'--encrypt','--input-type','json','--output-type','yaml','--filename-override',backup,'/dev/stdin'],{input:JSON.stringify(bundle),env,stdio:['pipe','pipe','pipe']});
  writeFileSync(candidate,encrypted,{mode:0o600,flag:'wx'});
  try {
    const checked=JSON.parse(execFileSync('sops',['--decrypt','--input-type','yaml','--output-type','json',candidate],{env,encoding:'utf8',stdio:['pipe','pipe','pipe']}));
    assert(JSON.stringify(checked)===JSON.stringify(bundle),'BACKUP_ROUNDTRIP_FAILED');
    assert(replace===existsSync(backup),'BACKUP_STATE_CHANGED');renameSync(candidate,backup);
  } finally {if(existsSync(candidate))unlinkSync(candidate);}
  record('encrypted_backup_verified');
}
async function main(){
  const args=process.argv.slice(2);
  assert([3,5].includes(args.length)&&['--git','--verify'].includes(args[0])&&args[1]==='--journal','INVALID_ARGS');
  assert(args.length===3||(args[0]==='--git'&&args[3]==='--resume-refusal'),'INVALID_RESUME_SCOPE');
  const mode=args[0],journalPath=args[2];assert(journalPath.startsWith('/'),'ABSOLUTE_JOURNAL_REQUIRED');
  writeFileSync(journalPath,'',{flag:'wx',mode:0o600});journal=journalPath;record('started',{mode});
  const {loadAuth,curlTransport}=await import(join(homedir(),'c/agents/harness/pi/packages/pi-gitea/scripts/api.mjs'));
  const auth=await loadAuth({expectedOrigin:origin}),transport=curlTransport();
  async function request(method,path,data,expected=[200],token=auth.token){
    stage=method+' '+path;record('request',{method,path});
    const r=await transport({method,url:origin+'/api/v1'+path,token,data});
    record('response',{method,path,status:r.status});assert(expected.includes(r.status),'HTTP_STATUS_REFUSED');
    return r.body.trim()?JSON.parse(r.body):null;
  }
  if(mode==='--git'){
    if(args.length===5){
      // Explicit reconciliation of a proven refusal, never a replay of an uncertain write.
      const prior=readFileSync(args[4],'utf8').trim().split('\n').map(JSON.parse);
      assert(prior.at(-1).event==='stopped'&&prior.at(-2).status===403&&prior.at(-2).path==='/admin/users','PRIOR_REFUSAL_NOT_PROVEN');
      record('reconcile_refused_setup',{journal:args[4]});
    }
    await request('GET','/users/'+account,undefined,[404]);
    assert(!existsSync(backup),'BACKUP_EXISTS');
    const keys=await request('GET','/repos/'+repo+'/keys?limit=50');
    assert(!keys.some(k=>k.title==='jasmine-mimirelation-879'),'KEY_ALREADY_REGISTERED');
    const observed=JSON.parse(ssh("python3 -c 'import pathlib,json; p=pathlib.Path(\"/var/lib/mimirelation-gitea\"); print(json.dumps(sorted(x.name for x in p.iterdir()) if p.exists() else None))'"));
    if(args.length===5)assert(JSON.stringify(observed)===JSON.stringify(['mimirelation-ed25519','mimirelation-ed25519.pub']),'UNEXPECTED_STATE');
    else assert(observed===null,'EXISTING_STATE_REFUSED');
    const code=readFileSync(join(here,'gitea-access.py'));
    const digest=createHash('sha256').update(code).digest('hex');
    record('install_helper',{sha256:digest});
    const installer=`import pathlib,hashlib,sys,os; os.umask(0o077); p=pathlib.Path("${remoteScript}"); assert not p.is_symlink(); assert not p.exists() or hashlib.sha256(p.read_bytes()).hexdigest()=="${digest}"; p.write_bytes(sys.stdin.buffer.read()); p.chmod(0o600)`;
    ssh("python3 -c '"+installer+"'",code);
    if(args.length===3){stage='prepare_key';record(stage);remote('prepare');}
    const bundle={...remote('export'),account,scopes};encrypt(bundle);
    const key=await request('POST','/repos/'+repo+'/keys',{title:'jasmine-mimirelation-879',key:bundle.public_key.trim(),read_only:false},[201]);
    assert(!key.read_only&&key.key.split(' ').slice(0,2).join(' ')===bundle.public_key.split(' ').slice(0,2).join(' '),'KEY_MISMATCH');record('deploy_key_verified',{id:key.id});
    stage='install_git';record(stage);remote('install-git');record('git_verified',remote('check'));
  }
  const bundle=decrypt();
  if(bundle.api_token){
    await request('GET','/repos/'+repo+'/hooks/2147483647',undefined,[404]);
    stage='api_checks_from_jasmine';record(stage);
    record('api_permissions_verified',{account,scopes,checks:remote('check-api')});
  }
  stage='check';const result=remote('check');assert(!result.api_configured||!!bundle.api_token,'USE_1PASSWORD_VERIFICATION');record('verified',result);console.log(JSON.stringify({outcome:'verified',mode,api:!!bundle.api_token,backup,journal}));
}
main().catch(()=>{if(journal)record('stopped',{stage});console.error(JSON.stringify({outcome:'stopped',stage,warning:'Inspect journal/live state. Never replay a mutating mode automatically.'}));process.exitCode=1;});
