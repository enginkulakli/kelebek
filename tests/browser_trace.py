"""Assertions for CI's disposable desktop profiles."""
import os,pathlib,sys,time
sys.path.insert(0,str(pathlib.Path(__file__).resolve().parents[1]/'windows'))
import keltrace

def start():
    if os.environ.get('GITHUB_ACTIONS')!='true':return None
    base=pathlib.Path(os.environ['LOCALAPPDATA'])/'Kelebek/Veriler' if os.name=='nt' else pathlib.Path.home()/'Library/Application Support/Kelebek'
    root=base/'Tanilama';keltrace.toggle(root,True);return root

def verify(root,browser):
    if root is None:return
    for _ in range(50):
        rows=keltrace.read(root)
        for op in {row['operation'] for row in rows if row.get('browser')==browser}:
            events=[r for r in rows if r['operation']==op]
            sent={r.get('source') for r in events if r['stage']=='selection' and r['result']=='selected'}
            done={r.get('source') for r in events if r['stage']=='download' and r['result']=='ok'}
            if sent & done and any(r['stage']=='queue' for r in events):
                print('CORRELATED_BROWSER_TRACE_OK',browser);return
        time.sleep(.2)
    raise AssertionError('Tarayıcı, kaynak ve tamamlanan görev eşleşmedi.')
