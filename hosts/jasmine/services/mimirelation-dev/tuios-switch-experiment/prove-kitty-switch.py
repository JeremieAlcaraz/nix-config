#!/usr/bin/env python3
"""Experiment only: isolated Kitty/TUIOS, two owned remote sessions, no install."""
import hashlib,json,os,pathlib,shlex,subprocess,tempfile,time,uuid
STATE=pathlib.Path('~/.local/state/infra/tuios-worktree-picker-audit/switch-experiment')
BINARY=STATE/'tuios-audit859';STOCK='/opt/homebrew/bin/tuios'
KITTY='/Applications/kitty.app/Contents/MacOS/kitty'
TOKEN=uuid.uuid4().hex[:6];SERVER='s859'+TOKEN
SESSIONS=['a859-'+TOKEN,'b859-'+TOKEN]
base=pathlib.Path(tempfile.mkdtemp(prefix='tuios-859-kitty-'))
socket=base/'kitty.sock';config=base/'config/tuios';config.mkdir(parents=True)
result={'token':TOKEN,'server':SERVER,'sessions':SESSIONS,'binarySha256':hashlib.sha256(BINARY.read_bytes()).hexdigest(),'stockBinarySha256':hashlib.sha256(pathlib.Path(STOCK).read_bytes()).hexdigest(),'kittyVersion':subprocess.run([KITTY,'--version'],check=True,capture_output=True,text=True).stdout.strip()}
def ssh(code,check=True):
 p=subprocess.run(['ssh','-o','BatchMode=yes','mimirelation',code],capture_output=True,text=True,timeout=20)
 if check and p.returncode:raise RuntimeError(p.stderr[:1000])
 return p

def cli(*args,check=True):return ssh(shlex.join(['/root/.local/bin/tuios',*args]),check=check)
def jsoncli(*args):return json.loads(cli(*args).stdout)
def remote_json(path):
 return json.loads(ssh('python3 -c '+shlex.quote('import pathlib;print(pathlib.Path('+repr(path)+').read_text())')).stdout)
def wait(test,seconds=10):
 deadline=time.monotonic()+seconds
 while True:
  value=test()
  if value:return value
  if time.monotonic()>=deadline:raise RuntimeError('readiness deadline')
  time.sleep(.1)
remote=ssh("python3 -c 'import tempfile;print(tempfile.mkdtemp(prefix=\"tuios-859-switch-\",dir=\"/var/tmp\"))'").stdout.strip()
result['remoteArtifacts']=remote
before=jsoncli('ls','--json');owner_sessions={s['name']:s['id'] for s in before}
result['ownerSessionsBefore']=owner_sessions
probe='''import json,os,pathlib,subprocess,tty,termios,time
p=pathlib.Path(__file__).parent;table=json.loads((p/"targets.json").read_text());session=os.environ["TUIOS_SESSION"]
client=os.environ.get("TUIOS_CLIENT_ID", "");target=table[session]
opened={"client":client,"session":session,"pane":os.environ.get("TUIOS_ACTIVE_PANE_ID"),"target":target,"openedNs":time.time_ns()}
(p/"opened.json").write_text(json.dumps(opened))
print("WORKTREE PROOF — target: "+target["session"],flush=True)
print("Enter: join existing view; Escape: cancel",flush=True)
old=termios.tcgetattr(0);tty.setraw(0)
try:key=os.read(0,1)
finally:termios.tcsetattr(0,termios.TCSADRAIN,old)
answer={"client":client,"source":session,"target":target["session"],"key":key.hex(),"openedNs":opened["openedNs"]}
if key in (b"\\r",b"\\n"):
 if not client:raise RuntimeError("originating client ID missing")
 subprocess.run(["/root/.local/bin/tuios","focus-window",target["window"],"--session",target["session"],"--json"],check=True,capture_output=True,timeout=10)
 r=subprocess.run(["/root/.local/bin/tuios","switch-session",target["session"],"--client",client,"--json"],capture_output=True,text=True,timeout=15)
 answer.update(exitCode=r.returncode,response=json.loads(r.stdout) if r.returncode==0 else {},error=r.stderr[:800])
else:answer["cancelled"]=True
(p/"selected.json").write_text(json.dumps(answer))
'''
ssh('python3 -c '+shlex.quote('import pathlib;(pathlib.Path('+repr(remote)+')/"probe.py").write_text('+repr(probe)+')'))
(config/'config.toml').write_text('''[startup]
daemon = true
tiled = true
[keybindings.prefix_mode]
prefix_workspace_switcher = []
[hosts.jasmine]
addr = "mimirelation"
command = "/root/.local/bin/tuios"
ssh_options = ["-o", "ForwardAgent=no"]
[[keybindings.command]]
key = "prefix+W"
type = "popup"
name = "switch-proof"
command = "/usr/bin/python3 '''+remote+'''/probe.py"
''')
env=os.environ.copy();env.update(XDG_CONFIG_HOME=str(base/'config'),XDG_STATE_HOME=str(base/'state'),XDG_CACHE_HOME=str(base/'cache'),TERM='xterm-kitty')
for key in list(env):
 if key.startswith('TUIOS_') or key in ('TMUX','TMUX_PANE','KITTY_WINDOW_ID','KITTY_LISTEN_ON'):env.pop(key,None)
def control(*args,check=True):
 return subprocess.run([KITTY,'@','--to','unix:'+str(socket),*args],env=env,check=check,capture_output=True,text=True,timeout=12)
def screens():
 data=json.loads(control('ls').stdout)
 return [w for osw in data for tab in osw['tabs'] for w in tab['windows']]
def clients(session=None):
 rows=jsoncli('list-clients','--json')
 return [r for r in rows if r['session']==session] if session else rows
def session_of(client):return next((r['session'] for r in clients() if r['client_id']==client),None)
def windows(session):return jsoncli('list-windows','-s',session,'--json')
created=[];kitty=None
try:
 for session in SESSIONS:
  cli('new',session,'--detach','--cwd',remote);created.append(session)
 first=windows(SESSIONS[0])['focused_window_id']
 second=jsoncli('new-window','existing-target','--session',SESSIONS[1],'--cwd',remote,'--workspace','2','--json','--','/bin/sleep','300')['window_id']
 table={SESSIONS[0]:{'session':SESSIONS[1],'window':second},SESSIONS[1]:{'session':SESSIONS[0],'window':first}}
 ssh('python3 -c '+shlex.quote('import pathlib;(pathlib.Path('+repr(remote)+')/"targets.json").write_text('+repr(json.dumps(table))+')'))
 log=(base/'kitty.log').open('w')
 kitty=subprocess.Popen([KITTY,'--config','NONE','--override','allow_remote_control=yes','--override','close_on_child_death=yes','--override','macos_quit_when_last_window_closed=yes','--listen-on','unix:'+str(socket),'--title','TUIOS 859 isolated experiment',str(BINARY),'--server',SERVER,'attach','--host','jasmine',SESSIONS[0]],env=env,stdout=log,stderr=subprocess.STDOUT,start_new_session=True)
 wait(lambda:socket.exists(),15)
 view=wait(lambda:screens())[0]['id']
 primary=wait(lambda:clients(SESSIONS[0]))[0]['client_id']
 result.update(kittyViewId=view,primaryClient=primary)
 # Stock observer in the same remote session. Targeting never falls back to -s.
 observer_view=int(control('launch','--type=tab','--keep-focus','--title','stock observer',STOCK,'--server',SERVER,'attach','--host','jasmine',SESSIONS[0]).stdout.strip())
 observer=wait(lambda:next((c for c in clients(SESSIONS[0]) if c['client_id']!=primary),None))['client_id']
 result.update(observerViewId=observer_view,observerClient=observer)
 time.sleep(1)
 stock=cli('switch-session',SESSIONS[1],'--client',observer,'--json',check=False)
 assert stock.returncode and 'switch_session came from host jasmine' in stock.stderr
 assert session_of(observer)==SESSIONS[0]
 result['stockControl']={'refused':True,'message':stock.stderr[:800]}
 transitions=[];last_open=0
 for index in range(10):
  source=SESSIONS[index%2];target=SESSIONS[(index+1)%2]
  assert session_of(primary)==source and session_of(observer)==SESSIONS[0]
  control('send-key','--match','id:'+str(view),'ctrl+b');time.sleep(.12)
  control('send-key','--match','id:'+str(view),'shift+w')
  def fresh():
   try:d=remote_json(remote+'/opened.json')
   except RuntimeError:return None
   return d if d['openedNs']>last_open else None
  opened=wait(fresh);last_open=opened['openedNs'];assert opened['client']==primary and opened['session']==source
  text=control('get-text','--match','id:'+str(view)).stdout
  assert 'WORKTREE PROOF' in text
  if index==0:(STATE/'kitty-popup.txt').write_text(text)
  control('send-key','--match','id:'+str(view),'enter')
  wait(lambda:session_of(primary)==target)
  def selection():
   try:d=remote_json(remote+'/selected.json')
   except RuntimeError:return None
   return d if d.get('openedNs')==opened['openedNs'] else None
  selected=wait(selection);assert selected['exitCode']==0 and selected['client']==primary
  assert session_of(observer)==SESSIONS[0]
  expected=table[source]['window'];assert windows(target)['focused_window_id']==expected
  wait(lambda:len(windows(SESSIONS[0])['windows'])==1 and len(windows(SESSIONS[1])['windows'])==2)
  transitions.append({'from':source,'to':target,'client':primary,'focusedView':expected,'observerStayed':True})
 result['transitions']=transitions
 # Escape must leave both clients on their current session and create no view.
 control('send-key','--match','id:'+str(view),'ctrl+b');time.sleep(.12);control('send-key','--match','id:'+str(view),'shift+w')
 opened=wait(fresh);last_open=opened['openedNs']
 control('send-key','--match','id:'+str(view),'escape')
 wait(lambda:remote_json(remote+'/selected.json').get('cancelled'))
 assert session_of(primary)==SESSIONS[0] and session_of(observer)==SESSIONS[0]
 assert len(windows(SESSIONS[0])['windows'])==1 and len(windows(SESSIONS[1])['windows'])==2
 result['escapeCancels']=True;result['noDuplicateViews']=True;result['realKittyRenderingAndKeys']=True
 (STATE/'kitty-returned.txt').write_text(control('get-text','--match','id:'+str(view)).stdout)
 result['outcome']='verified'
except Exception as error:
 result['outcome']='partial';result['errorType']=type(error).__name__;result['error']=str(error)[:1200]
 raise
finally:
 (STATE/('kitty-proof-'+TOKEN+'-before-cleanup.json')).write_text(json.dumps(result,indent=2)+'\n')
 if kitty:
  if socket.exists():control('close-window','--match','all',check=False)
  try:kitty.wait(timeout=5)
  except subprocess.TimeoutExpired:
   kitty.terminate()
   try:kitty.wait(timeout=2)
   except subprocess.TimeoutExpired:kitty.kill();kitty.wait(timeout=2)
 subprocess.run([STOCK,'--server',SERVER,'kill-server'],env=env,capture_output=True,text=True,timeout=12)
 for session in reversed(created):cli('kill-session',session)
 after=jsoncli('ls','--json')
 result['cleanupSessionsAbsent']=not set(SESSIONS)&{s['name'] for s in after}
 result['ownerSessionsPreserved']={s['name']:s['id'] for s in after}==owner_sessions
 result['artifactBase']=str(base)
 (STATE/'kitty-proof.json').write_text(json.dumps(result,indent=2)+'\n')
 print(json.dumps(result,indent=2),flush=True)
