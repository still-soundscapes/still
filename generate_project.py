"""Dependency-free declarative Xcode project generator. Run with Python 3.
Source of truth: this specification plus Sources/ (version numbers read from macOS-Info.plist).
Never hand-edit the pbxproj.
"""
from pathlib import Path
import argparse,hashlib,json,plistlib
parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('--spatial-capabilities', action='store_true', help='Request paid-team spatial profile/head-pose capabilities')
parser.add_argument('--bundle-id', default='local.still.noise', help='Base bundle identifier shared by Still and StillWidgets')
parser.add_argument('--team-id', default=None, help='Optional Apple Developer Team ID written to both targets')
parser.add_argument('--build-number', default=None, help='Optional CFBundleVersion override (defaults to macOS-Info.plist)')
args=parser.parse_args()
spatial=args.spatial_capabilities
bundle_id=args.bundle_id
team_id=args.team_id
ROOT=Path(__file__).resolve().parent
with (ROOT/'macOS-Info.plist').open('rb') as f:
    _macos_info=plistlib.load(f)
MARKETING_VERSION=str(_macos_info['CFBundleShortVersionString'])
CURRENT_PROJECT_VERSION=str(args.build_number if args.build_number is not None else _macos_info['CFBundleVersion'])
objects={}
def uid(s):return hashlib.sha1(s.encode()).hexdigest()[:24].upper()
def q(s):return json.dumps(str(s))
def obj(name,content):
    k=uid(name);objects[k]=content;return k
def arr(a):return '('+','.join(a)+(',' if a else '')+')'

files=[];builds=[]
shared_ref=None
for p in sorted((ROOT/'Sources').rglob('*')):
    parts=p.relative_to(ROOT).parts
    if 'SDT' in parts or 'StillWidgets' in parts:continue
    if p.suffix not in ('.swift','.cpp','.c'):continue
    rel=str(p.relative_to(ROOT));typ={'.swift':'sourcecode.swift','.cpp':'sourcecode.cpp.cpp','.c':'sourcecode.c.c'}[p.suffix]
    f=obj(rel,f'isa = PBXFileReference; lastKnownFileType = {typ}; path = {q(rel)}; sourceTree = SOURCE_ROOT;')
    if p.name=='StillLiveActivityShared.swift':shared_ref=f
    files.append(f);builds.append(obj('build'+rel,f'isa = PBXBuildFile; fileRef = {f};'))

privacy=obj('PrivacyInfo.xcprivacy','isa = PBXFileReference; lastKnownFileType = text.xml; path = PrivacyInfo.xcprivacy; sourceTree = SOURCE_ROOT;')
files.append(privacy)
privacyBuild=obj('build PrivacyInfo.xcprivacy',f'isa = PBXBuildFile; fileRef = {privacy};')
strings=obj('Localizable.xcstrings','isa = PBXFileReference; lastKnownFileType = text.json.xcstrings; path = Localizable.xcstrings; sourceTree = SOURCE_ROOT;')
files.append(strings)
stringsBuild=obj('build Localizable.xcstrings',f'isa = PBXBuildFile; fileRef = {strings};')
app_resource_builds=[privacyBuild,stringsBuild]
if (ROOT/'AppShortcuts.xcstrings').is_file():
    shortcuts=obj('AppShortcuts.xcstrings','isa = PBXFileReference; lastKnownFileType = text.json.xcstrings; path = AppShortcuts.xcstrings; sourceTree = SOURCE_ROOT;')
    files.append(shortcuts)
    app_resource_builds.append(obj('build AppShortcuts.xcstrings',f'isa = PBXBuildFile; fileRef = {shortcuts};'))
assets=obj('Assets.xcassets','isa = PBXFileReference; lastKnownFileType = folder.assetcatalog; path = Assets.xcassets; sourceTree = SOURCE_ROOT;')
files.append(assets)
assetsBuild=obj('build Assets.xcassets',f'isa = PBXBuildFile; fileRef = {assets};')
app_resource_builds.append(assetsBuild)

product=obj('product','isa = PBXFileReference; explicitFileType = wrapper.application; path = Still.app; sourceTree = BUILT_PRODUCTS_DIR;')
product_refs=[product]

has_widgets=(ROOT/'Sources/StillWidgets').is_dir()
widget_target=None
embed_phase=None
target_deps=[]

if has_widgets:
    widget_builds=[]
    for p in sorted((ROOT/'Sources/StillWidgets').rglob('*.swift')):
        rel=str(p.relative_to(ROOT))
        f=obj(rel,f'isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = {q(rel)}; sourceTree = SOURCE_ROOT;')
        files.append(f);widget_builds.append(obj('wbuild'+rel,f'isa = PBXBuildFile; fileRef = {f};'))
    if shared_ref:
        widget_builds.append(obj('wbuild_shared',f'isa = PBXBuildFile; fileRef = {shared_ref};'))
    widget_product=obj('widget_product','isa = PBXFileReference; explicitFileType = "wrapper.app-extension"; path = StillWidgets.appex; sourceTree = BUILT_PRODUCTS_DIR;')
    product_refs.append(widget_product)
    widget_sources=obj('widget_sources',f'isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = {arr(widget_builds)}; runOnlyForDeploymentPostprocessing = 0;')
    widget_frameworks=obj('widget_frameworks','isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = (); runOnlyForDeploymentPostprocessing = 0;')
    widget_strings_build=obj('wbuild_strings',f'isa = PBXBuildFile; fileRef = {strings};')
    widget_resources=obj('widget_resources',f'isa = PBXResourcesBuildPhase; buildActionMask = 2147483647; files = {arr([widget_strings_build])}; runOnlyForDeploymentPostprocessing = 0;')
    wconfigs=[]
    for conf in ('Debug','Release'):
        wsettings={
            'PRODUCT_NAME':'StillWidgets',
            'PRODUCT_BUNDLE_IDENTIFIER':'$(STILL_APP_BUNDLE_IDENTIFIER).widgets',
            'IPHONEOS_DEPLOYMENT_TARGET':'17.0',
            'SDKROOT':'iphoneos',
            'SUPPORTED_PLATFORMS':'iphoneos iphonesimulator',
            'TARGETED_DEVICE_FAMILY':'1,2',
            'SWIFT_VERSION':'5.0',
            'INFOPLIST_FILE':'StillWidgets-Info.plist',
            'CODE_SIGN_STYLE':'Automatic',
            'SKIP_INSTALL':'YES',
            'APPLICATION_EXTENSION_API_ONLY':'YES',
            'LD_RUNPATH_SEARCH_PATHS':'$(inherited) @executable_path/Frameworks @executable_path/../../Frameworks',
            'SWIFT_ACTIVE_COMPILATION_CONDITIONS':'$(inherited) DEBUG STILL_WIDGET_EXTENSION' if conf=='Debug' else '$(inherited) STILL_WIDGET_EXTENSION',
            'SWIFT_OPTIMIZATION_LEVEL':'-O' if conf=='Release' else '-Onone',
            'ENABLE_USER_SCRIPT_SANDBOXING':'YES',
            'DEBUG_INFORMATION_FORMAT':'dwarf-with-dsym' if conf=='Release' else 'dwarf',
            'MARKETING_VERSION':MARKETING_VERSION,
            'CURRENT_PROJECT_VERSION':CURRENT_PROJECT_VERSION,
        }
        if team_id:
            wsettings['DEVELOPMENT_TEAM']=team_id
        wtext=' '.join(f'{k} = {q(v)};' for k,v in wsettings.items())
        wconfigs.append(obj('widgetconfig'+conf,f'isa = XCBuildConfiguration; buildSettings = {{ {wtext} }}; name = {conf};'))
    wtcl=obj('widgettargetconfig',f'isa = XCConfigurationList; buildConfigurations = {arr(wconfigs)}; defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;')
    widget_target=obj('widget_target',f'isa = PBXNativeTarget; buildConfigurationList = {wtcl}; buildPhases = {arr([widget_sources,widget_frameworks,widget_resources])}; buildRules = (); dependencies = (); name = StillWidgets; productName = StillWidgets; productReference = {widget_product}; productType = "com.apple.product-type.app-extension";')
    embed_file=obj('embed_widget',f'isa = PBXBuildFile; fileRef = {widget_product}; settings = {{ ATTRIBUTES = (RemoveHeadersOnCopy, ); }};')
    embed_phase=obj('embed_extensions',f'isa = PBXCopyFilesBuildPhase; buildActionMask = 2147483647; dstPath = ""; dstSubfolderSpec = 13; files = {arr([embed_file])}; name = "Embed Foundation Extensions"; runOnlyForDeploymentPostprocessing = 0;')

products=obj('products',f'isa = PBXGroup; children = {arr(product_refs)}; name = Products; sourceTree = "<group>";')
rootgroup=obj('group',f'isa = PBXGroup; children = {arr(files+[products])}; sourceTree = "<group>";')
sources=obj('sources',f'isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = {arr(builds)}; runOnlyForDeploymentPostprocessing = 0;')
frameworks=obj('frameworks','isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = (); runOnlyForDeploymentPostprocessing = 0;')
resources=obj('resources',f'isa = PBXResourcesBuildPhase; buildActionMask = 2147483647; files = {arr(app_resource_builds)}; runOnlyForDeploymentPostprocessing = 0;')

configs=[];projconfigs=[]
for conf in ('Debug','Release'):
    swift_conds=['$(inherited)']
    if conf=='Debug':
        swift_conds.append('DEBUG')
    if spatial:
        swift_conds.append('STILL_SPATIAL_CAPABILITIES')
    settings={'PRODUCT_NAME':'Still','PRODUCT_BUNDLE_IDENTIFIER':'$(STILL_APP_BUNDLE_IDENTIFIER)','IPHONEOS_DEPLOYMENT_TARGET':'17.0','SDKROOT':'iphoneos','SUPPORTED_PLATFORMS':'iphoneos iphonesimulator','TARGETED_DEVICE_FAMILY':'1,2','SWIFT_VERSION':'5.0','CLANG_CXX_LANGUAGE_STANDARD':'c++17','INFOPLIST_FILE':'iOS-Info.plist','ASSETCATALOG_COMPILER_APPICON_NAME':'AppIcon','SWIFT_INCLUDE_PATHS':'$(SRCROOT)/Sources/NoiseDSP/include','HEADER_SEARCH_PATHS':'"$(SRCROOT)/Sources/NoiseDSP/include"','GCC_C_LANGUAGE_STANDARD':'c11','CODE_SIGN_STYLE':'Automatic','CODE_SIGN_ENTITLEMENTS':'Still.entitlements' if spatial else '', 'SWIFT_ACTIVE_COMPILATION_CONDITIONS':' '.join(swift_conds),'SWIFT_OPTIMIZATION_LEVEL':'-O' if conf=='Release' else '-Onone','GCC_OPTIMIZATION_LEVEL':'3' if conf=='Release' else '0','GCC_PREPROCESSOR_DEFINITIONS':'$(inherited) NDEBUG=1' if conf=='Release' else '$(inherited)','ENABLE_USER_SCRIPT_SANDBOXING':'YES','DEBUG_INFORMATION_FORMAT':'dwarf-with-dsym' if conf=='Release' else 'dwarf','MARKETING_VERSION':MARKETING_VERSION,'CURRENT_PROJECT_VERSION':CURRENT_PROJECT_VERSION}
    if team_id:
        settings['DEVELOPMENT_TEAM']=team_id
    text=' '.join(f'{k} = {q(v)};' for k,v in settings.items())
    configs.append(obj('target'+conf,f'isa = XCBuildConfiguration; buildSettings = {{ {text} }}; name = {conf};'))
    projconfigs.append(obj('project'+conf,f'isa = XCBuildConfiguration; buildSettings = {{ CLANG_ENABLE_MODULES = YES; STILL_APP_BUNDLE_IDENTIFIER = {q(bundle_id)}; }}; name = {conf};'))

tcl=obj('targetconfig',f'isa = XCConfigurationList; buildConfigurations = {arr(configs)}; defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;')
pcl=obj('projectconfig',f'isa = XCConfigurationList; buildConfigurations = {arr(projconfigs)}; defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;')

project_id=uid('project')
if widget_target:
    proxy=obj('widget_proxy',f'isa = PBXContainerItemProxy; containerPortal = {project_id}; proxyType = 1; remoteGlobalIDString = {widget_target}; remoteInfo = StillWidgets;')
    dep=obj('widget_dep',f'isa = PBXTargetDependency; target = {widget_target}; targetProxy = {proxy};')
    target_deps.append(dep)

app_phases=[sources,frameworks,resources]+([embed_phase] if embed_phase else [])
target=obj('target',f'isa = PBXNativeTarget; buildConfigurationList = {tcl}; buildPhases = {arr(app_phases)}; buildRules = (); dependencies = {arr(target_deps)}; name = Still; productName = Still; productReference = {product}; productType = "com.apple.product-type.application";')
all_targets=[target]+([widget_target] if widget_target else [])
objects[project_id]=f'isa = PBXProject; attributes = {{ LastUpgradeCheck = 1600; TargetAttributes = {{ {target} = {{ SystemCapabilities = {{ com.apple.BackgroundModes = {{ enabled = 1; }}; }}; }}; }}; }}; buildConfigurationList = {pcl}; compatibilityVersion = "Xcode 14.0"; developmentRegion = en; hasScannedForEncodings = 0; knownRegions = (en,Base,es,fr,de,it,"pt-BR",ja,ko,"zh-Hans","zh-Hant"); mainGroup = {rootgroup}; productRefGroup = {products}; projectDirPath = ""; projectRoot = ""; targets = {arr(all_targets)};'

folder=ROOT/'Still.xcodeproj';folder.mkdir(exist_ok=True)
(folder/'project.pbxproj').write_text('// !$*UTF8*$!\n{ archiveVersion = 1; classes = {}; objectVersion = 56; objects = {\n'+'\n'.join(f'{key} = {{ {val} }};' for key,val in objects.items())+f'\n}}; rootObject = {project_id}; }}\n')
print('Generated Still.xcodeproj')
