#!/usr/bin/env python3
"""Generate a dependency-free Xcode UI-test project from the SwiftPM source folders.

The host has its own bundle ID and includes test fixtures that are excluded from SwiftPM builds.
Regenerate after adding/removing Swift files; scripts/test-ui.sh does this automatically.
"""
import hashlib
import json
from pathlib import Path

root = Path(__file__).resolve().parent.parent
project = root / '.build/ui-tests/ViperUITests.xcodeproj'
project.mkdir(parents=True, exist_ok=True)
objects = {}


def uid(name):
    return hashlib.sha256(name.encode()).hexdigest()[:24].upper()


def add(key, isa, **fields):
    objects[uid(key)] = {'isa': isa, **fields}
    return uid(key)


def ref(path, filetype):
    return add('file:' + path, 'PBXFileReference', lastKnownFileType=filetype, path=path, sourceTree='<group>')


def sources(folder, extras=()):
    paths = sorted(str(p.relative_to(root)) for p in (root / folder).glob('**/*.swift')) + list(extras)
    refs = [ref(path, 'sourcecode.swift') for path in paths]
    builds = [add('build:' + path, 'PBXBuildFile', fileRef=reference) for path, reference in zip(paths, refs)]
    return refs, add('sources:' + folder, 'PBXSourcesBuildPhase', buildActionMask=2147483647, files=builds, runOnlyForDeploymentPostprocessing=0)


core_refs, core_sources = sources('Sources/ViperCore')
app_refs, app_sources = sources('Sources/Viper', ['Tests/ViperUITests/Support/UITestEnvironment.swift'])
test_refs, test_sources = sources('Tests/ViperUITests/Cases')
core_product = add('core-product', 'PBXFileReference', explicitFileType='archive.ar', path='libViperCore.a', sourceTree='BUILT_PRODUCTS_DIR')
app_product = add('app-product', 'PBXFileReference', explicitFileType='wrapper.application', path='ViperUITestHost.app', sourceTree='BUILT_PRODUCTS_DIR')
test_product = add('test-product', 'PBXFileReference', explicitFileType='wrapper.cfbundle', path='ViperUITests.xctest', sourceTree='BUILT_PRODUCTS_DIR')
products = add('products', 'PBXGroup', children=[core_product, app_product, test_product], name='Products', sourceTree='<group>')
main_group = add('main-group', 'PBXGroup', children=core_refs + app_refs + test_refs + [products], path=str(root), sourceTree='<absolute>')
core_link = add('core-link', 'PBXBuildFile', fileRef=core_product)
frameworks = add('app-frameworks', 'PBXFrameworksBuildPhase', buildActionMask=2147483647, files=[core_link], runOnlyForDeploymentPostprocessing=0)
icons = ref('Resources/CatalogIcons', 'folder')
objects[main_group]['children'].append(icons)
icons_build = add('icons-build', 'PBXBuildFile', fileRef=icons)
fonts = ref('Sources/Viper/Fonts', 'folder')
objects[main_group]['children'].append(fonts)
fonts_build = add('fonts-build', 'PBXBuildFile', fileRef=fonts)
resources = add('resources', 'PBXResourcesBuildPhase', buildActionMask=2147483647, files=[icons_build, fonts_build], runOnlyForDeploymentPostprocessing=0)


def configurations(name, settings):
    configurations = []
    for config in ['Debug', 'Release']:
        values = {**settings}
        values['SWIFT_OPTIMIZATION_LEVEL'] = '-Onone' if config == 'Debug' else '-O'
        values['SWIFT_ACTIVE_COMPILATION_CONDITIONS'] = 'DEBUG VIPER_UI_TESTING' if config == 'Debug' else 'VIPER_UI_TESTING'
        configurations.append(add(name + config, 'XCBuildConfiguration', buildSettings=values, name=config))
    return add(name + '-configs', 'XCConfigurationList', buildConfigurations=configurations, defaultConfigurationIsVisible=0, defaultConfigurationName='Debug')


project_settings = dict(SDKROOT='macosx', SUPPORTED_PLATFORMS='macosx', MACOSX_DEPLOYMENT_TARGET='14.0', SWIFT_VERSION='5.0', CLANG_ENABLE_MODULES='YES', ENABLE_TESTABILITY='YES', CODE_SIGN_IDENTITY='-', CODE_SIGN_STYLE='Manual', ENABLE_APP_SANDBOX='NO', ONLY_ACTIVE_ARCH='YES', SWIFT_STRICT_CONCURRENCY='minimal')
project_config = configurations('project', project_settings)
core_config = configurations('core', dict(PRODUCT_NAME='ViperCore', DEFINES_MODULE='YES', SKIP_INSTALL='YES'))
app_config = configurations('app', dict(PRODUCT_NAME='ViperUITestHost', PRODUCT_MODULE_NAME='Viper', PRODUCT_BUNDLE_IDENTIFIER='app.viper.cleaner.uitest-host', GENERATE_INFOPLIST_FILE='YES', INFOPLIST_KEY_CFBundleDisplayName='Viper UI Tests', INFOPLIST_KEY_NSPrincipalClass='NSApplication', LD_RUNPATH_SEARCH_PATHS='$(inherited) @executable_path/../Frameworks', SWIFT_INCLUDE_PATHS='$(BUILT_PRODUCTS_DIR)'))
test_config = configurations('test', dict(PRODUCT_NAME='ViperUITests', PRODUCT_BUNDLE_IDENTIFIER='app.viper.cleaner.uitests', GENERATE_INFOPLIST_FILE='YES', TEST_TARGET_NAME='ViperUITestHost', LD_RUNPATH_SEARCH_PATHS='$(inherited) @executable_path/../Frameworks @loader_path/../Frameworks', SWIFT_INCLUDE_PATHS='$(BUILT_PRODUCTS_DIR)'))


def dependency(name, target):
    proxy = add(name + '-proxy', 'PBXContainerItemProxy', containerPortal=uid('project'), proxyType=1, remoteGlobalIDString=uid(target), remoteInfo=target)
    return add(name + '-dependency', 'PBXTargetDependency', target=uid(target), targetProxy=proxy)


core_dep = dependency('app-core', 'ViperCore')
app_dep = dependency('tests-app', 'ViperUITestHost')
core = add('ViperCore', 'PBXNativeTarget', buildConfigurationList=core_config, buildPhases=[core_sources], buildRules=[], dependencies=[], name='ViperCore', productName='ViperCore', productReference=core_product, productType='com.apple.product-type.library.static')
app = add('ViperUITestHost', 'PBXNativeTarget', buildConfigurationList=app_config, buildPhases=[app_sources, frameworks, resources], buildRules=[], dependencies=[core_dep], name='ViperUITestHost', productName='ViperUITestHost', productReference=app_product, productType='com.apple.product-type.application')
tests = add('ViperUITests', 'PBXNativeTarget', buildConfigurationList=test_config, buildPhases=[test_sources], buildRules=[], dependencies=[app_dep], name='ViperUITests', productName='ViperUITests', productReference=test_product, productType='com.apple.product-type.bundle.ui-testing')
add('project', 'PBXProject', attributes={'BuildIndependentTargetsInParallel': 'YES', 'LastUpgradeCheck': '1500', 'TargetAttributes': {tests: {'TestTargetID': app}}}, buildConfigurationList=project_config, compatibilityVersion='Xcode 14.0', developmentRegion='en', hasScannedForEncodings=0, knownRegions=['en', 'Base'], mainGroup=main_group, productRefGroup=products, projectDirPath='', projectRoot='', targets=[core, app, tests])


def encode(value):
    if isinstance(value, dict):
        return '{\n' + '\n'.join(f'{json.dumps(str(k))} = {encode(v)};' for k, v in value.items()) + '\n}'
    if isinstance(value, list):
        return '(' + ', '.join(encode(v) for v in value) + ')'
    return json.dumps(value)


(project / 'project.pbxproj').write_text('// !$*UTF8*$!\n' + encode(dict(archiveVersion=1, classes={}, objectVersion=56, objects=objects, rootObject=uid('project'))))
scheme_dir = project / 'xcshareddata/xcschemes'
scheme_dir.mkdir(parents=True, exist_ok=True)


def buildable(target, product):
    return f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{uid(target)}" BuildableName="{product}" BlueprintName="{target}" ReferencedContainer="container:ViperUITests.xcodeproj"/>'


(scheme_dir / 'ViperUITests.xcscheme').write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="1500" version="1.3">
  <BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries>
    <BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="NO" buildForArchiving="NO" buildForAnalyzing="YES">{buildable('ViperUITestHost', 'ViperUITestHost.app')}</BuildActionEntry>
    <BuildActionEntry buildForTesting="YES" buildForRunning="NO" buildForProfiling="NO" buildForArchiving="NO" buildForAnalyzing="YES">{buildable('ViperUITests', 'ViperUITests.xctest')}</BuildActionEntry>
  </BuildActionEntries></BuildAction>
  <TestAction buildConfiguration="Debug" selectedDebuggerIdentifier="" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.PosixSpawn" shouldUseLaunchSchemeArgsEnv="YES"><Testables><TestableReference skipped="NO" parallelizable="NO">{buildable('ViperUITests', 'ViperUITests.xctest')}</TestableReference></Testables></TestAction>
  <LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="YES" debugDocumentVersioning="YES" debugServiceExtension="internal" allowLocationSimulation="YES"><BuildableProductRunnable runnableDebuggingMode="0">{buildable('ViperUITestHost', 'ViperUITestHost.app')}</BuildableProductRunnable></LaunchAction>
</Scheme>
''')
print(project)
