set -eux

# copy lc
curl -fsSL -o dylibify_main.m https://raw.githubusercontent.com/LiveContainer/dylibify/master/main.m
clang dylibify_main.m -framework Foundation -fobjc-arc -o dylibify
chmod +x dylibify

ARCH="$(uname -m)"
if [ "$ARCH" = "arm64" ]; then
  LDID_URL="https://github.com/ProcursusTeam/ldid/releases/download/v2.1.5-procursus8/ldid_macosx_arm64"
else
  LDID_URL="https://github.com/ProcursusTeam/ldid/releases/download/v2.1.5-procursus8/ldid_macosx_x86_64"
fi
curl -fsSL -o ./ldid "$LDID_URL"
chmod +x ./ldid

# move lc to working folder
mv "$archive_path.xcarchive/Products/Applications" Payload

# temporarily move sidestore support framrwork to tmp before zip
mkdir tmp
mv Payload/LiveContainer.app/Frameworks/SideStoreSupport.framework ./tmp

zip -r "${ipa_name:-$scheme}.ipa" "Payload" -x "._*" -x ".DS_Store" -x "__MACOSX"

mv ./tmp/SideStoreSupport.framework Payload/LiveContainer.app/Frameworks

# put sidestore related keys into Info.plist and settings bundle
/usr/libexec/PlistBuddy -c 'Add :ALTAppGroups array' ./Payload/LiveContainer.app/Info.plist
/usr/libexec/PlistBuddy -c 'Add :ALTAppGroups: string group.com.SideStore.SideStore' ./Payload/LiveContainer.app/Info.plist

/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:1 dict" ./Payload/LiveContainer.app/Info.plist
/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:1:CFBundleURLName string com.kdt.livecontainer.sidestoreurlscheme" ./Payload/LiveContainer.app/Info.plist
/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:1:CFBundleURLSchemes array" ./Payload/LiveContainer.app/Info.plist
/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:1:CFBundleURLSchemes:0 string sidestore" ./Payload/LiveContainer.app/Info.plist
/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:2 dict" ./Payload/LiveContainer.app/Info.plist
/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:2:CFBundleURLName string com.kdt.livecontainer.sidestorebackupurlscheme" ./Payload/LiveContainer.app/Info.plist
/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:2:CFBundleURLSchemes array" ./Payload/LiveContainer.app/Info.plist
/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:2:CFBundleURLSchemes:0 string sidestore-com.kdt.livecontainer" ./Payload/LiveContainer.app/Info.plist

/usr/libexec/PlistBuddy -c "Add :INIntentsSupported array" ./Payload/LiveContainer.app/Info.plist
/usr/libexec/PlistBuddy -c "Add :INIntentsSupported:0 string RefreshAllIntent" ./Payload/LiveContainer.app/Info.plist
/usr/libexec/PlistBuddy -c "Add :INIntentsSupported:1 string ViewAppIntent" ./Payload/LiveContainer.app/Info.plist
/usr/libexec/PlistBuddy -c "Add :NSUserActivityTypes array" ./Payload/LiveContainer.app/Info.plist
/usr/libexec/PlistBuddy -c "Add :NSUserActivityTypes:0 string RefreshAllIntent" ./Payload/LiveContainer.app/Info.plist
/usr/libexec/PlistBuddy -c "Add :NSUserActivityTypes:1 string ViewAppIntent" ./Payload/LiveContainer.app/Info.plist

/usr/libexec/PlistBuddy -c "Add :PreferenceSpecifiers:3:Type string PSToggleSwitchSpecifier" ./Payload/LiveContainer.app/Settings.bundle/Root.plist
/usr/libexec/PlistBuddy -c "Add :PreferenceSpecifiers:3:Title string Open SideStore" ./Payload/LiveContainer.app/Settings.bundle/Root.plist
/usr/libexec/PlistBuddy -c "Add :PreferenceSpecifiers:3:Key string LCOpenSideStore" ./Payload/LiveContainer.app/Settings.bundle/Root.plist
/usr/libexec/PlistBuddy -c "Add :PreferenceSpecifiers:3:DefaultValue bool false" ./Payload/LiveContainer.app/Settings.bundle/Root.plist

# download SideStore bundle from upstream LiveContainer+SideStore nightly IPA
mkdir -p tmp/upstream_lc
curl -fsSL -o tmp/upstream_lc/LiveContainer+SideStore.ipa https://github.com/LiveContainer/LiveContainer/releases/download/nightly/LiveContainer+SideStore.ipa
unzip -oq tmp/upstream_lc/LiveContainer+SideStore.ipa -d tmp/upstream_lc

# SideStore framework (already dylibified + LCAppInfo.plist included in upstream LiveContainer+SideStore.ipa)
rm -rf ./Payload/LiveContainer.app/Frameworks/SideStoreApp.framework
cp -R ./tmp/upstream_lc/Payload/LiveContainer.app/Frameworks/SideStoreApp.framework ./Payload/LiveContainer.app/Frameworks/SideStoreApp.framework
if [ ! -f ./Payload/LiveContainer.app/Frameworks/SideStoreApp.framework/LCAppInfo.plist ]; then
  cp ./.github/sidelc/LCAppInfo.plist ./Payload/LiveContainer.app/Frameworks/SideStoreApp.framework/
fi
./ldid -S"" ./Payload/LiveContainer.app/Frameworks/SideStoreApp.framework/SideStore

# copy intents & AppIntents metadata from upstream LiveContainer+SideStore.ipa
cp ./tmp/upstream_lc/Payload/LiveContainer.app/Intents.intentdefinition ./Payload/LiveContainer.app/
cp ./tmp/upstream_lc/Payload/LiveContainer.app/ViewApp.intentdefinition ./Payload/LiveContainer.app/
rm -rf ./Payload/LiveContainer.app/Metadata.appintents
cp -R ./tmp/upstream_lc/Payload/LiveContainer.app/Metadata.appintents ./Payload/LiveContainer.app/Metadata.appintents

# LiveWidgetExtension from upstream LiveContainer+SideStore.ipa
rm -rf ./Payload/LiveContainer.app/PlugIns/LiveWidgetExtension.appex
cp -R ./tmp/upstream_lc/Payload/LiveContainer.app/PlugIns/LiveWidgetExtension.appex ./Payload/LiveContainer.app/PlugIns/LiveWidgetExtension.appex

# Sign
rm -rf .zsign_cache
find Payload -type d -name "_CodeSignature" -exec rm -rf {} + 2>/dev/null || true

./ldid -S.github/sidelc/LiveWidgetExtension_adhoc.xml ./Payload/LiveContainer.app/PlugIns/LiveWidgetExtension.appex/LiveWidgetExtension

# package
zip -r "${ipa_name:-$scheme}+SideStore.ipa" "Payload" -x "._*" -x ".DS_Store" -x "__MACOSX"