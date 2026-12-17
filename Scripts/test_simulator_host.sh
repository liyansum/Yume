#!/usr/bin/env bash
# Build a disposable simulator host. The native interpreter libraries are
# device-only. No changes made here enter the shipping Xcode project.
set -euo pipefail
root="$(pwd)"
tmp="$(mktemp -d "$RUNNER_TEMP/yume-simulator.XXXXXX")"
screens="$RUNNER_TEMP/YumeScreens"
mkdir -p "$screens"
python3 Scripts/generate_runtime_probes.py --output "$tmp/probes"
cp -R Yume.xcodeproj YumeApp "$tmp/"
ln -s "$root/YumeCore" "$tmp/YumeCore"
ln -s "$root/ThirdParty" "$tmp/ThirdParty"
cd "$tmp"
mv YumeApp/RuntimeProviders Providers
python3 - <<'PY'
from pathlib import Path
import re, zipfile
pbx = Path('Yume.xcodeproj/project.pbxproj')
s = re.sub(r'^\s*A4[0-9]+ /\* (Build Native Runtimes|Copy Runtime Resource Trees) \*/,','',pbx.read_text(),flags=re.M)
pbx.write_text(re.sub(r'OTHER_LDFLAGS = \(.*?\);','OTHER_LDFLAGS = ("-lbz2", "-liconv", "-lz");',s,flags=re.S))
providers = ['mkxp','aetherkiri_onscripter','aetherkiri_kirikiri','renios','art3m1s']
Path('YumeApp/NoNativeProviders.c').write_text(''.join(
    'const void *yume_'+name+'_runtime_provider(void) { return 0; }\n' for name in providers))
app = Path('YumeApp/App/YumeApp.swift')
app.write_text(app.read_text().replace('RootView(model: model)', """RootView(model: model)
                .task {
                    try? await Task.sleep(for: .seconds(1))
                    if CommandLine.arguments.contains("--import") {
                        let urls = ["Orchid", "Paper Moon", "Horizon", "Meadow"].compactMap {
                            Bundle.main.url(forResource: $0, withExtension: "zip")
                        }
                        await model.importSources(urls)
                        model.dismissImportNotice()
                    }
                    if CommandLine.arguments.contains("--play"), let game = model.games.first(where: {
                        $0.engine.id.rawValue == "rpg-maker-mz"
                    }) {
                        await model.launch(game)
                    }
                }"""))
for label, name in [('Orchid','renpy8'),('Paper Moon','rgss3'),('Horizon','kirikiri'),('Meadow','web-mz')]:
    with zipfile.ZipFile('probes/'+name+'.zip') as src, zipfile.ZipFile('YumeApp/Resources/'+label+'.zip','w') as dst:
        for path in src.namelist():
            data = src.read(path)
            if path.endswith('.js'):
                data += b"\ndocument.getElementById('save').click();\n"
            dst.writestr(path, data)
PY
device="$(xcrun simctl list devices available -j | python3 -c 'import json,sys
print(next(d["udid"] for k,v in json.load(sys.stdin)["devices"].items() if "iOS" in k for d in v if d["name"].startswith("iPhone")))')"
xcrun simctl boot "$device" || xcrun simctl bootstatus "$device" -b
xcodebuild -project Yume.xcodeproj -scheme Yume -configuration Debug \
  -destination "platform=iOS Simulator,id=$device" -derivedDataPath "$tmp/DD" \
  CODE_SIGNING_ALLOWED=NO build
xcrun simctl bootstatus "$device" -b
app=com.example.yume.development
xcrun simctl install "$device" "$tmp/DD/Build/Products/Debug-iphonesimulator/Yume.app"
xcrun simctl launch "$device" "$app" --import
sleep 9
xcrun simctl io "$device" screenshot "$screens/library.png"
container="$(xcrun simctl get_app_container "$device" "$app" data)"
for count in 1 2; do
    xcrun simctl launch --terminate-running-process "$device" "$app" --play
    for attempt in {1..30}; do
        if python3 - "$container" "$count" <<'PY'
from pathlib import Path
import json,sys
root = Path(sys.argv[1])/'Library/Application Support/Yume'
saves = [json.loads(p.read_bytes()) for p in root.rglob('local-storage.json')]
sys.exit(0 if any(s.get('yume-probe') == sys.argv[2] for s in saves) else 1)
PY
        then break; fi
        sleep 1
    done
    sleep 2
    xcrun simctl io "$device" screenshot "$screens/player-$count.png"
    if [[ $attempt -eq 30 ]]; then
        find "$container/Library/Application Support/Yume" -name '*.jsonl' -exec tail -n 12 {} \;
        exit 1
    fi
done
echo 'WKWebView save survived a full application restart.'
