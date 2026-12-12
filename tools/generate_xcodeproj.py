#!/usr/bin/env python3
"""Generate Swapper.xcodeproj/project.pbxproj from the Swapper/ sources.

Run after adding/removing Swift files:
    python tools/generate_xcodeproj.py
Deterministic 24-hex object IDs are derived from file paths, so re-running
is idempotent and diffs stay small.
"""
import hashlib
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC_DIR = os.path.join(ROOT, "Swapper")
OUT_DIR = os.path.join(ROOT, "Swapper.xcodeproj")
OUT_PATH = os.path.join(OUT_DIR, "project.pbxproj")


def oid(kind: str, name: str) -> str:
    return hashlib.md5(f"{kind}:{name}".encode()).hexdigest()[:24].upper()


def main() -> int:
    swift_files = sorted(
        f for f in os.listdir(SRC_DIR) if f.endswith(".swift")
    )
    if not swift_files:
        print("No Swift sources found in", SRC_DIR, file=sys.stderr)
        return 1

    project_id = oid("project", "Swapper")
    target_id = oid("target", "Swapper")
    product_id = oid("product", "Swapper.app")
    main_group_id = oid("group", "<main>")
    app_group_id = oid("group", "Swapper")
    products_group_id = oid("group", "Products")
    sources_phase_id = oid("phase", "Sources")
    frameworks_phase_id = oid("phase", "Frameworks")
    resources_phase_id = oid("phase", "Resources")
    proj_debug_id = oid("config", "project-debug")
    proj_release_id = oid("config", "project-release")
    tgt_debug_id = oid("config", "target-debug")
    tgt_release_id = oid("config", "target-release")
    proj_list_id = oid("configlist", "project")
    tgt_list_id = oid("configlist", "target")

    file_refs = {}   # filename -> object id
    build_files = {}  # filename -> buildfile id
    for name in swift_files:
        file_refs[name] = oid("file", name)
        build_files[name] = oid("buildfile", name)

    assets_name = "Assets.xcassets"
    info_name = "Info.plist"
    assets_ref = oid("file", assets_name)
    assets_build = oid("buildfile", assets_name)
    info_ref = oid("file", info_name)
    info_build = oid("buildfile", info_name)

    def buildfile_comment(name):
        return f"{build_files[name]} /* {name} in Sources */"

    lines = []
    add = lines.append
    add("// !$*UTF8*$!")
    add("{")
    add("\tarchiveVersion = 1;")
    add("\tclasses = {")
    add("\t};")
    add("\tobjectVersion = 56;")
    add("\tobjects = {")

    # PBXBuildFile
    add("")
    add("/* Begin PBXBuildFile section */")
    for name in swift_files:
        add(f"\t\t{build_files[name]} /* {name} in Sources */ = {{isa = PBXBuildFile; fileRef = {file_refs[name]} /* {name} */; }};")
    add(f"\t\t{assets_build} /* {assets_name} in Resources */ = {{isa = PBXBuildFile; fileRef = {assets_ref} /* {assets_name} */; }};")
    add(f"\t\t{info_build} /* {info_name} in Resources */ = {{isa = PBXBuildFile; fileRef = {info_ref} /* {info_name} */; }};")
    add("/* End PBXBuildFile section */")

    # PBXFileReference
    add("")
    add("/* Begin PBXFileReference section */")
    for name in swift_files:
        add(f'\t\t{file_refs[name]} /* {name} */ = {{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = {name}; sourceTree = "<group>"; }};')
    add(f'\t\t{assets_ref} /* {assets_name} */ = {{isa = PBXFileReference; lastKnownFileType = folder.assetcatalog; path = {assets_name}; sourceTree = "<group>"; }};')
    add(f'\t\t{info_ref} /* {info_name} */ = {{isa = PBXFileReference; lastKnownFileType = text.plist.xml; path = {info_name}; sourceTree = "<group>"; }};')
    add(f'\t\t{product_id} /* Swapper.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = Swapper.app; sourceTree = BUILT_PRODUCTS_DIR; }};')
    add("/* End PBXFileReference section */")

    # PBXFrameworksBuildPhase
    add("")
    add("/* Begin PBXFrameworksBuildPhase section */")
    add(f"\t\t{frameworks_phase_id} /* Frameworks */ = {{")
    add("\t\t\tisa = PBXFrameworksBuildPhase;")
    add("\t\t\tbuildActionMask = 2147483647;")
    add("\t\t\tfiles = (")
    add("\t\t\t);")
    add("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
    add("\t\t};")
    add("/* End PBXFrameworksBuildPhase section */")

    # PBXGroup
    add("")
    add("/* Begin PBXGroup section */")
    src_children = ",\n".join(
        [f"\t\t\t\t{file_refs[n]} /* {n} */" for n in swift_files]
        + [f"\t\t\t\t{assets_ref} /* {assets_name} */", f"\t\t\t\t{info_ref} /* {info_name} */"]
    )
    add(f"\t\t{app_group_id} /* Swapper */ = {{")
    add("\t\t\tisa = PBXGroup;")
    add("\t\t\tchildren = (")
    add(src_children + ",")
    add("\t\t\t);")
    add("\t\t\tpath = Swapper;")
    add('\t\t\tsourceTree = "<group>";')
    add("\t\t};")
    add(f"\t\t{products_group_id} /* Products */ = {{")
    add("\t\t\tisa = PBXGroup;")
    add("\t\t\tchildren = (")
    add(f"\t\t\t\t{product_id} /* Swapper.app */,")
    add("\t\t\t);")
    add('\t\t\tname = Products;')
    add('\t\t\tsourceTree = "<group>";')
    add("\t\t};")
    add(f"\t\t{main_group_id} = {{")
    add("\t\t\tisa = PBXGroup;")
    add("\t\t\tchildren = (")
    add(f"\t\t\t\t{app_group_id} /* Swapper */,")
    add(f"\t\t\t\t{products_group_id} /* Products */,")
    add("\t\t\t);")
    add('\t\t\tsourceTree = "<group>";')
    add("\t\t};")
    add("/* End PBXGroup section */")

    # PBXNativeTarget
    add("")
    add("/* Begin PBXNativeTarget section */")
    add(f"\t\t{target_id} /* Swapper */ = {{")
    add("\t\t\tisa = PBXNativeTarget;")
    add("\t\t\tbuildConfigurationList = " + tgt_list_id + " /* Build configuration list for PBXNativeTarget \"Swapper\" */;")
    add("\t\t\tbuildPhases = (")
    add(f"\t\t\t\t{sources_phase_id} /* Sources */,")
    add(f"\t\t\t\t{frameworks_phase_id} /* Frameworks */,")
    add(f"\t\t\t\t{resources_phase_id} /* Resources */,")
    add("\t\t\t);")
    add("\t\t\tbuildRules = (")
    add("\t\t\t);")
    add("\t\t\tdependencies = (")
    add("\t\t\t);")
    add('\t\t\tname = Swapper;')
    add('\t\t\tproductName = Swapper;')
    add(f"\t\t\tproductReference = {product_id} /* Swapper.app */;")
    add('\t\t\tproductType = "com.apple.product-type.application";')
    add("\t\t};")
    add("/* End PBXNativeTarget section */")

    # PBXProject
    add("")
    add("/* Begin PBXProject section */")
    add(f"\t\t{project_id} /* Project object */ = {{")
    add("\t\t\tisa = PBXProject;")
    add("\t\t\tattributes = {")
    add("\t\t\t\tBuildIndependentTargetsInParallel = 1;")
    add("\t\t\t\tLastSwiftUpdateCheck = 1400;")
    add("\t\t\t\tLastUpgradeCheck = 1400;")
    add("\t\t\t\tTargetAttributes = {")
    add(f"\t\t\t\t\t{target_id} = {{")
    add("\t\t\t\t\t\tCreatedOnToolsVersion = 14.0;")
    add("\t\t\t\t\t};")
    add("\t\t\t\t};")
    add("\t\t\t};")
    add("\t\t\tbuildConfigurationList = " + proj_list_id + " /* Build configuration list for PBXProject \"Swapper\" */;")
    add("\t\t\tcompatibilityVersion = \"Xcode 14.0\";")
    add("\t\t\tdevelopmentRegion = en;")
    add("\t\t\thasScannedForEncodings = 0;")
    add("\t\t\tknownRegions = (")
    add("\t\t\t\ten,")
    add("\t\t\t\tBase,")
    add("\t\t\t);")
    add(f"\t\t\tmainGroup = {main_group_id};")
    add("\t\t\tproductRefGroup = " + products_group_id + " /* Products */;")
    add("\t\t\tprojectDirPath = \"\";")
    add("\t\t\tprojectRoot = \"\";")
    add("\t\t\ttargets = (")
    add(f"\t\t\t\t{target_id} /* Swapper */,")
    add("\t\t\t);")
    add("\t\t};")
    add("/* End PBXProject section */")

    # PBXResourcesBuildPhase
    add("")
    add("/* Begin PBXResourcesBuildPhase section */")
    add(f"\t\t{resources_phase_id} /* Resources */ = {{")
    add("\t\t\tisa = PBXResourcesBuildPhase;")
    add("\t\t\tbuildActionMask = 2147483647;")
    add("\t\t\tfiles = (")
    add(f"\t\t\t\t{assets_build} /* {assets_name} in Resources */,")
    add(f"\t\t\t\t{info_build} /* {info_name} in Resources */,")
    add("\t\t\t);")
    add("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
    add("\t\t};")
    add("/* End PBXResourcesBuildPhase section */")

    # PBXSourcesBuildPhase
    add("")
    add("/* Begin PBXSourcesBuildPhase section */")
    add(f"\t\t{sources_phase_id} /* Sources */ = {{")
    add("\t\t\tisa = PBXSourcesBuildPhase;")
    add("\t\t\tbuildActionMask = 2147483647;")
    add("\t\t\tfiles = (")
    for name in swift_files:
        add(f"\t\t\t\t{buildfile_comment(name)},")
    add("\t\t\t);")
    add("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
    add("\t\t};")
    add("/* End PBXSourcesBuildPhase section */")

    # XCBuildConfiguration
    project_common = [
        "ALWAYS_SEARCH_USER_PATHS = NO;",
        "CLANG_ANALYZER_NONNULL = YES;",
        "CLANG_ENABLE_MODULES = YES;",
        "CLANG_ENABLE_OBJC_ARC = YES;",
        "COPY_PHASE_STRIP = NO;",
        "DEBUG_INFORMATION_FORMAT = dwarf;",
        'GCC_C_LANGUAGE_STANDARD = gnu17;',
        "GCC_NO_COMMON_BLOCKS = YES;",
        "GCC_OPTIMIZATION_LEVEL = 0;",
        "GCC_PREPROCESSOR_DEFINITIONS = (",
        "\t\t\t\t\"DEBUG=1\",",
        "\t\t\t\t\"$(inherited)\",",
        "\t\t\t);",
        "IPHONEOS_DEPLOYMENT_TARGET = 17.0;",
        "MTL_ENABLE_DEBUG_INFO = YES;",
        "ONLY_ACTIVE_ARCH = YES;",
        "SWIFT_ACTIVE_COMPILATION_CONDITIONS = DEBUG;",
        "SWIFT_OPTIMIZATION_LEVEL = -Onone;",
    ]
    project_release = [
        "ALWAYS_SEARCH_USER_PATHS = NO;",
        "CLANG_ANALYZER_NONNULL = YES;",
        "CLANG_ENABLE_MODULES = YES;",
        "CLANG_ENABLE_OBJC_ARC = YES;",
        "COPY_PHASE_STRIP = NO;",
        "DEBUG_INFORMATION_FORMAT = \"dwarf-with-dsym\";",
        'GCC_C_LANGUAGE_STANDARD = gnu17;',
        "GCC_NO_COMMON_BLOCKS = YES;",
        "IPHONEOS_DEPLOYMENT_TARGET = 17.0;",
        "MTL_ENABLE_DEBUG_INFO = NO;",
        "SWIFT_COMPILATION_MODE = wholemodule;",
        "SWIFT_OPTIMIZATION_LEVEL = \"-O\";",
        "VALIDATE_PRODUCT = YES;",
    ]
    target_common = [
        "ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;",
        "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME = AccentColor;",
        "CODE_SIGN_STYLE = Automatic;",
        "CURRENT_PROJECT_VERSION = 1;",
        "GENERATE_INFOPLIST_FILE = NO;",
        "INFOPLIST_FILE = Swapper/Info.plist;",
        "IPHONEOS_DEPLOYMENT_TARGET = 17.0;",
        "LD_RUNPATH_SEARCH_PATHS = (",
        "\t\t\t\t\"$(inherited)\",",
        "\t\t\t\t\"@executable_path/Frameworks\",",
        "\t\t\t);",
        "MARKETING_VERSION = 1.0;",
        "PRODUCT_BUNDLE_IDENTIFIER = com.swapper.ios;",
        'PRODUCT_NAME = "$(TARGET_NAME)";',
        "SWIFT_VERSION = 5.0;",
        'TARGETED_DEVICE_FAMILY = "1,2";',
    ]

    def config(oid_, name, settings):
        add(f"\t\t{oid_} /* {name} */ = {{")
        add("\t\t\tisa = XCBuildConfiguration;")
        add("\t\t\tbuildSettings = {")
        for s in settings:
            add(f"\t\t\t\t{s}")
        add("\t\t\t};")
        add(f"\t\t\tname = {name};")
        add("\t\t};")

    add("")
    add("/* Begin XCBuildConfiguration section */")
    config(proj_debug_id, "Debug", project_common)
    config(proj_release_id, "Release", project_release)
    config(tgt_debug_id, "Debug", target_common)
    config(tgt_release_id, "Release", target_common)
    add("/* End XCBuildConfiguration section */")

    # XCConfigurationList
    add("")
    add("/* Begin XCConfigurationList section */")
    for list_id, debug_id, release_id, label in [
        (proj_list_id, proj_debug_id, proj_release_id, 'PBXProject "Swapper"'),
        (tgt_list_id, tgt_debug_id, tgt_release_id, 'PBXNativeTarget "Swapper"'),
    ]:
        add(f"\t\t{list_id} /* Build configuration list for {label} */ = {{")
        add("\t\t\tisa = XCConfigurationList;")
        add("\t\t\tbuildConfigurations = (")
        add(f"\t\t\t\t{debug_id} /* Debug */,")
        add(f"\t\t\t\t{release_id} /* Release */,")
        add("\t\t\t);")
        add("\t\t\tdefaultConfigurationIsVisible = 0;")
        add("\t\t\tdefaultConfigurationName = Release;")
        add("\t\t};")
    add("/* End XCConfigurationList section */")

    add("\t};")
    add(f"\trootObject = {project_id} /* Project object */;")
    add("}")

    os.makedirs(OUT_DIR, exist_ok=True)
    with open(OUT_PATH, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines) + "\n")

    print(f"Wrote {OUT_PATH} ({len(swift_files)} Swift files)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
