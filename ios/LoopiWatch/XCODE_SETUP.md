# Apple Watch STEP 1 — Mac / Xcode setup

Windows에서 준비한 소스만으로는 iOS·watchOS 빌드가 되지 않습니다. 아래는 MacBook + Xcode에서 해야 하는 절차입니다.

## 전제

- Xcode 15+ (SwiftUI watchOS 앱)
- Apple Developer 계정
- 페어링된 iPhone + Apple Watch (실기기 권장; WatchConnectivity 시뮬레이터는 제한적)
- 현재 iOS 번들 ID: `com.example.loopiWeb` (`ios/Runner.xcodeproj`)

## A. Runner 브릿지 확인

`PlayerRemoteWatchBridge` 는 `ios/Runner/AppDelegate.swift` 안에 포함되어 있습니다.
별도 Swift 파일을 Runner 타깃에 추가할 필요는 없습니다. `project.pbxproj` 도 Windows에서 수정하지 않았습니다.

1. `ios/Runner.xcworkspace` 를 Xcode로 연다 (`.xcodeproj` 단독이 아님).
2. `AppDelegate.swift` 가 `WatchConnectivity` 를 import 하고 `PlayerRemoteWatchBridge.start()` 를 호출하는지 확인.
3. Runner 타깃이 정상 컴파일되는지 한 번 빌드해 본다.

## B. watchOS Companion Target 생성

1. File → New → Target…
2. **watchOS** → **App** (SwiftUI lifecycle).
3. Product Name: `LoopiWatch`
4. Bundle Identifier: `com.example.loopiWeb.watchkitapp`  
   (또는 팀 정책에 맞는 `$(IPHONE_BUNDLE_ID).watchkitapp`)
5. Embed in Application: **Runner**
6. Include Notification Scene: **No** (STEP 1 불필요)

생성 직후 Xcode가 만든 기본 `ContentView` / `*App.swift` 는 삭제하거나 비우고, 아래 준비 소스를 타깃에 넣습니다.

## C. 준비된 Watch 소스 연결

Target **LoopiWatch** 에 다음 파일을 추가합니다 (`ios/LoopiWatch/`).

| 파일 | 역할 |
|------|------|
| `LoopiWatchApp.swift` | `@main` 진입점 |
| `ContentView.swift` | 재생/일시정지·이전·다음·재시작 UI |
| `WatchSessionClient.swift` | WCSession 송신 |
| `Info.plist` | Companion bundle 설정 |

`Info.plist` 의 `WKCompanionAppBundleIdentifier` 가 Runner의 `PRODUCT_BUNDLE_IDENTIFIER` 와 일치하는지 확인합니다 (기본값 `com.example.loopiWeb`).

Xcode가 타깃용 Info.plist 를 자동 생성했다면, 위 키들을 그 파일에 병합하고 중복 `@main` 이 없도록 합니다.

## D. Signing & Capabilities

1. **Runner** 와 **LoopiWatch** 모두 동일 Team 으로 Signing 설정.
2. WatchConnectivity 는 별도 Capability 토글이 필수는 아님 (companion 관계로 동작).
3. Bundle ID / App Group 을 나중에 바꿀 경우 `WKCompanionAppBundleIdentifier` 도 함께 수정.

## E. 빌드 순서

1. Scheme: **Runner** → 실기기 iPhone에 설치.
2. Scheme: **LoopiWatch** → 페어링된 Apple Watch에 설치 (또는 Runner 설치 시 Embed 로 함께 배포).
3. iPhone에서 Loopi → Practice Mode 루틴 재생 화면 진입 (핸들러 attach 필수).
4. Watch에서 버튼 탭 → iPhone 재생 반응 확인.
5. Watch UI의 reachability / Sent / Failed 문구로 연결·거부 확인.

## F. 실패 시 체크

| 증상 | 확인 |
|------|------|
| `iPhone not reachable` | iPhone 잠금·앱 백그라운드·Bluetooth/Wi‑Fi; 앱을 포그라운드로 |
| `Failed: no_handler` / rejected | Practice Mode 화면이 열려 attach 되었는지 |
| `invalid_command` | payload 문자열이 Flutter `parseCommand` 허용 목록과 동일한지 |
| 컴파일 오류 `WatchConnectivity` / bridge | `AppDelegate.swift` 포함 여부·iOS deployment target |

## G. STEP 1에서 하지 않는 것

- A/B 지점 설정, 임의 구간 선택, 배속, 재생 상태 동기화 UI
- `transferUserInfo` / `updateApplicationContext` 지연 큐로 재생 명령 재실행
- Android Wear / Web 변경
- 스토어 배포
