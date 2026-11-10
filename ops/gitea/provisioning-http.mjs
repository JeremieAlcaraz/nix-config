/** API transport: credentials only in curl's stdin; fixed HTTPS origin, no redirects. */
import {execFileSync} from 'node:child_process';
import {CredentialError} from './one-password.mjs';
export const ORIGIN='https://host.tailnet.example';
export function giteaRequest({method,path,token,basic,otp,data,expected=[200]},run=execFileSync){
  if(!/^(GET|POST|PUT|PATCH|DELETE)$/.test(method)||!path.startsWith('/')||/[\r\n\0]/.test(path)||!!token===!!basic)throw new CredentialError('INVALID_API_REQUEST');
  if(basic&&(!basic.username||!basic.password||basic.username.includes(':')))throw new CredentialError('INVALID_BASIC_AUTH');
  if(otp&&!/^\d{6}$/.test(otp))throw new CredentialError('INVALID_API_OTP');
  const authorization=token?'token '+token:'Basic '+Buffer.from(basic.username+':'+basic.password).toString('base64');
  const lines=['silent','show-error','proto = "=https"','max-time = 35','connect-timeout = 10',
    'request = '+JSON.stringify(method),'url = '+JSON.stringify(ORIGIN+'/api/v1'+path),
    'header = '+JSON.stringify('Authorization: '+authorization),'header = "Content-Type: application/json"','write-out = "\\n%{http_code}"'];
  if(otp)lines.push('header = '+JSON.stringify('X-Gitea-OTP: '+otp));
  if(data!==undefined)lines.push('data = '+JSON.stringify(JSON.stringify(data)));
  let result;
  try{result=run('curl',['--disable','--config','-'],{input:lines.join('\n')+'\n',encoding:'utf8',stdio:['pipe','pipe','pipe'],timeout:40000,maxBuffer:4*1024*1024});}
  catch{throw new CredentialError('API_TRANSPORT_UNCERTAIN');}
  const match=/\n(\d{3})$/.exec(result);
  if(!match)throw new CredentialError('API_RESPONSE_UNCERTAIN');
  const status=Number(match[1]);
  if(!expected.includes(status))throw new CredentialError('API_HTTP_'+status);
  const body=result.slice(0,match.index);
  if(!body.trim())return null;
  try{return JSON.parse(body);}catch{throw new CredentialError('API_JSON_UNCERTAIN');}
}
