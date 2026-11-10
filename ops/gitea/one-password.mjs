/** Exact-item 1Password access. No listing, desktop login or plaintext/argv secrets. */
import {execFileSync} from 'node:child_process';

export const OP_ACCOUNT='my.1password.eu';
export class CredentialError extends Error {constructor(code){super(code);this.code=code;}}
function requireValue(test,code){if(!test)throw new CredentialError(code);}
export function reference(value){
  requireValue(value&&typeof value==='object'&&['vault','item'].every(k=>typeof value[k]==='string'&&value[k].trim()&&!/[\r\n\0]/.test(value[k])),'INVALID_OP_REFERENCE');
  requireValue(!value.vault.startsWith('-')&&!value.item.startsWith('-'),'INVALID_OP_REFERENCE');
  return value;
}
export function field(item,name){
  const found=(item?.fields??[]).filter(f=>f.id===name||f.label===name);
  requireValue(found.length===1&&typeof found[0].value==='string'&&found[0].value.length>0,'MISSING_OR_AMBIGUOUS_OP_FIELD');
  return found[0].value;
}
export class OnePassword {
  constructor({run=execFileSync,env=process.env}={}){this.run=run;this.env=env;}
  command(args,input,{json=true}={}){
    requireValue(!!this.env.TMUX,'OP_TMUX_REQUIRED');
    try{return this.run('op',[...args,'--account',OP_ACCOUNT,...(json?['--format','json']:[])],{input,encoding:'utf8',env:this.env,stdio:['pipe','pipe','pipe'],maxBuffer:2*1024*1024,timeout:60000});}
    catch(e){
      // Only classify a known exact-item miss. Never expose the raw exception.
      const message=typeof e?.stderr==='string'?e.stderr:'';
      if(/isn't an item in the|item[^\n]*not found|no item[^\n]*found/i.test(message))throw new CredentialError('OP_ITEM_NOT_FOUND');
      throw new CredentialError('OP_COMMAND_FAILED');
    }
  }
  get(ref){reference(ref);let item;
    try{item=JSON.parse(this.command(['item','get',ref.item,'--vault',ref.vault]));}
    catch(e){if(e instanceof CredentialError)throw e;throw new CredentialError('OP_INVALID_RESPONSE');}
    requireValue(typeof item.id==='string'&&typeof item.title==='string'&&Array.isArray(item.fields),'OP_INVALID_RESPONSE');
    requireValue(item.id===ref.item||item.title===ref.item,'OP_ITEM_REFERENCE_DRIFT');
    return item;
  }
  otp(ref){
    reference(ref);
    const value=this.command(['item','get',ref.item,'--vault',ref.vault,'--otp'],undefined,{json:false}).trim();
    requireValue(/^\d{6}$/.test(value),'INVALID_OP_OTP');return value;
  }
  absent(ref){
    reference(ref);requireValue(/^[a-z][a-z0-9]*(?:-[a-z0-9]+)*$/.test(ref.item),'INVALID_OP_ITEM_TITLE');
    try{this.get(ref);throw new CredentialError('OP_ITEM_ALREADY_EXISTS');}
    catch(e){if(e.code!=='OP_ITEM_NOT_FOUND')throw e;}
  }
  create(ref,values,{url,notes=''}){
    reference(ref);requireValue(/^[a-z][a-z0-9]*(?:-[a-z0-9]+)*$/.test(ref.item),'INVALID_OP_ITEM_TITLE');
    this.absent(ref);
    requireValue(Object.keys(values).length>0&&Object.values(values).every(v=>typeof v==='string'),'INVALID_OP_VALUES');
    const sensitive=new Set(['api_token','password','ssh_private_key']);
    const document={title:ref.item,category:'API_CREDENTIAL',urls:[{href:url,primary:true}],
      fields:[...Object.entries(values).map(([label,value])=>({id:label,label,type:sensitive.has(label)?'CONCEALED':'STRING',value})),{id:'notesPlain',label:'notesPlain',type:'STRING',purpose:'NOTES',value:notes}]};
    let created;
    try{created=JSON.parse(this.command(['item','create','--template','/dev/stdin','--vault',ref.vault],JSON.stringify(document)));}
    catch(e){if(e instanceof CredentialError)throw e;throw new CredentialError('OP_CREATE_UNCERTAIN');}
    requireValue(typeof created.id==='string','OP_CREATE_UNCERTAIN');
    const result=this.get({...ref,item:created.id});
    requireValue(result.title===ref.item,'OP_POSTFLIGHT_FAILED');
    for(const [name,value] of Object.entries(values))requireValue(field(result,name)===value,'OP_POSTFLIGHT_FAILED');
    return {id:created.id,vault:ref.vault,title:result.title};
  }
}
