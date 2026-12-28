"""Build a single-place Share Sheet action. Only the shared item goes to EdgeRide."""
from pathlib import Path
import plistlib, subprocess, tempfile, uuid, sys

def action(kind,**params):
    return dict(WFWorkflowActionIdentifier='is.workflow.actions.'+kind,
                WFWorkflowActionParameters=dict(UUID=str(uuid.uuid4()).upper(),**params))

def output(a):
    return dict(Type='ActionOutput',OutputUUID=a['WFWorkflowActionParameters']['UUID'])

def attachment(value):
    return dict(WFSerializationType='WFTextTokenAttachment',Value=value)

def insert(prefix,value):
    return dict(WFSerializationType='WFTextTokenString',Value={
        'string':prefix+'\ufffc','attachmentsByRange':{'{%d, 1}'%len(prefix):value}})

# Keep the original link intact, including &, nested % escapes and Chinese text.
source=dict(Type='ExtensionInput')
encode=action('urlencode',WFEncodeMode='Encode',WFInput=insert('',source))
url=action('url',WFURLActionURL=insert('edgeride://navigate?text=',output(encode)))
launch=action('openurl',WFInput=attachment(output(url)))
workflow=dict(WFWorkflowName='骑行到这里',WFWorkflowClientVersion='4018.0.4',
    WFWorkflowMinimumClientVersion=900,WFWorkflowMinimumClientVersionString='900',
    WFWorkflowIcon=dict(WFWorkflowIconStartColor=2071128575,WFWorkflowIconGlyphNumber=59726),
    WFWorkflowInputContentItemClasses=['WFURLContentItem','WFStringContentItem','WFMapsLinkContentItem'],
    WFWorkflowOutputContentItemClasses=[],WFWorkflowHasOutputFallback=False,
    WFWorkflowImportQuestions=[],WFQuickActionSurfaces=[],WFWorkflowTypes=['ActionExtension'],
    WFWorkflowHasShortcutInputVariables=True,WFWorkflowActions=[encode,url,launch])
dest=Path(sys.argv[1]).resolve()
with tempfile.TemporaryDirectory() as tmp:
    src=Path(tmp)/'ride.shortcut'
    src.write_bytes(plistlib.dumps(workflow,fmt=plistlib.FMT_BINARY))
    subprocess.run(['shortcuts','sign','--mode','anyone','--input',src,'--output',dest],check=True)
