# DayStack App Store Submission Notes

## App Metadata Draft

- App name: DayStack
- Subtitle: AI sticker diary
- Category: Lifestyle
- Age rating direction: 4+
- Version: 1.0
- Bundle ID: `com.mingjam.DayStack`
- Minimum iOS: 17.0

## Short Description

DayStack turns objects in a photo into white-bordered stickers and drops them onto today's canvas with playful physics.

## Korean Description Draft

DayStack은 사진 속 사물을 AI로 오려 흰 테두리 스티커로 만들고, 오늘의 캘린더 캔버스에 물리 효과로 쌓아가는 iOS 앱입니다. 카메라나 앨범에서 사진을 고르면 앱 안에 포함된 Core ML 모델이 객체 후보를 찾고, 사용자는 남기고 싶은 스티커만 선택해 오늘에 떨어뜨릴 수 있습니다.

스티커는 손으로 움직일 수 있고, 휴대폰을 기울이면 중력 방향에 맞춰 반응합니다. 날짜별 캘린더와 상세 화면에서 하루를 다시 확인하고 이미지로 저장하거나 공유할 수 있습니다.

## Privacy Answers

- Tracking: No
- Data collection: No collected data
- Third-party analytics/ads: None
- Photo upload to server: None
- AI processing: On-device Core ML and Apple Vision APIs
- User-generated files: Sticker PNGs and JSON metadata are stored locally in the app container

## Permission Usage

- Camera: Used to take a photo and create stickers from objects in that photo
- Photo Library read: Used when the user selects an image from the photo picker
- Photo Library add: Used when the user saves a completed DayStack image
- Motion: Used to adjust sticker gravity based on device tilt

## Review Notes

DayStack's required AI feature works locally. To test it, tap the floating plus button, choose Camera or Album, select a photo with several everyday objects, wait for sticker candidates, select stickers, and tap the drop button. The generated stickers should appear on the Today canvas with physics, drag, haptics, and tilt behavior.

The app does not require login, network access, or a test account.

## Current Verification Evidence

- Debug build: passed
- Debug analyze: passed
- Release simulator build: passed
- Release iPhoneOS build with signing disabled: passed
- Archive: passed
- Release fresh install screenshots: `daystack-release-fresh-current.png`, `daystack-release-fresh-latest.png`, `daystack-release-fresh-after-a11yfix.png`
- Settings sheet screenshots: `daystack-settings-version-se.png`, `daystack-settings-header-normal-2.png`, `daystack-a11y-settings-header-2.png`
- Add flow accessibility screenshots: `daystack-a11y-add-picking-fixed.png`, `daystack-a11y-add-selection-fixed.png`, `daystack-a11y-add-analyzing-fixed.png`
- 40-sticker physics stress screenshots: `daystack-physics-final-40-t14.png`, `daystack-physics-final-40-t44.png`, `daystack-physics-optimized-40-t02.png`, `daystack-physics-optimized-40-t10.png`, `daystack-physics-optimized-40-t30.png`
- Compact calendar screenshots: `daystack-calendar-se-compact-final.png`, `daystack-calendar-se-a11y-compact-final.png`
- AI auto-drop analysis/today screenshots: `daystack-ai-autodrop-analyzing-width-fixed-2s.png`, `daystack-ai-autodrop-width-fixed-8s.png`, `daystack-visualdrop-autodrop-8s.png`
- Simulator photo save path reached `PhotoLibrarySaver.save` successfully after granting add-only Photos permission
- iPad day detail/share layout screenshot: `daystack-ipad-day-detail-share-safe.png`
- Archive bundle contains compiled Core ML models, app assets, app icons, executable, Info.plist, PkgInfo, embedded provisioning, signature resources, and privacy manifest only; no debug screenshots, HTML/PDF deliverables, or source `.pt` models are bundled
- Release/archive binary contains no debug launch flag strings such as `daystackStartSettings`, `daystackStressStickerCount`, `daystackAutoSaveToday`, or `daystackDebugExtraction`
- Source scan found no network APIs or external URLs; AI processing and storage are local to the app

## Remaining Real-Device Checks

- Camera permission prompt and capture flow on a physical iPhone
- CoreMotion tilt gravity feel on a physical iPhone
- 30+ sticker FPS on a physical iPhone
- Photo library save permission and saved image result
- App Store Connect signing, provisioning, validation, and upload
