# DayStack 제출 체크리스트

## 과제 조건

- 주제: AI를 활용한 스타트업 서비스 기획 및 구현
- 서비스명: DayStack
- 구현 플랫폼: iOS 앱
- 필수 AI 기능: Core ML 내장 모델 기반 사진 객체 누끼 스티커 생성
- 제출 산출물: 기획서 HTML/PDF, 발표 자료 HTML/PDF, 앱 소개 사이트, 구현 앱

## 산출물 파일

- `daystack-coreml-plan.html`: 제출용 서비스 기획서 HTML
- `daystack-coreml-plan.pdf`: 제출용 서비스 기획서 PDF
- `daystack-presentation.html`: 발표용 슬라이드 HTML
- `daystack-presentation.pdf`: 발표용 슬라이드 PDF
- `daystack-app-intro.html`: 별도 앱 소개 사이트
- `README.md`: 프로젝트 설명과 빌드 명령
- `app-store-submission.md`: App Store 메타데이터, 개인정보 답변, 심사 노트 초안

## 구현 앱

- Xcode 프로젝트: `DayStack.xcodeproj`
- Bundle ID: `com.mingjam.DayStack`
- 최소 iOS 버전: iOS 17.0
- 주요 기능:
  - 카메라/앨범 사진 입력
  - Core ML, Vision, adaptive 후처리 기반 스티커 후보 생성
  - 흰색 외곽선이 있는 투명 PNG 스티커 렌더링
  - 스티커 후보 선택 후 오늘 캔버스에 추가
  - 선택 화면 후보는 겹침 방지를 위해 신뢰도 상위 6개까지 표시
  - SpriteKit 물리 낙하, 충돌, 드래그
  - CoreMotion 기울기 중력
  - 햅틱 피드백
  - 날짜별 캘린더, 상세 보기, 이미지 저장/공유

## 최근 검증

- 소스 안정성:
  - Swift 소스의 명시적 `try!`, `as!`, force unwrap 패턴 제거 확인
  - `fatalError`, `preconditionFailure`, `assertionFailure`, `TODO`, `FIXME` 검색 결과 없음
  - fallback 스티커 마스크 생성 실패 시 원본 이미지로 안전하게 대체
  - 앱 시작 시 저장 JSON과 실제 스티커 PNG 파일을 대조해 누락 레코드와 고아 파일 정리
- 물리 캔버스 성능:
  - dynamic 스티커 수 제한, 저비용 visual drop, 빠른 freeze, compact collision body, frozen collider budget 적용
  - 대량 추가 시 overflow 스티커는 실제 dynamic body 없이 짧은 visual drop 후 정적화
  - 느린 프레임이 감지되면 dynamic 스티커 수와 frozen collider 예산을 일시적으로 줄이는 adaptive load shedding 적용
  - 일정 높이 위 스티커는 공중에서 멈춰 보이지 않도록 freeze하지 않고 아래 방향 속도를 보정
  - 최신 40개 스트레스 화면에서 1.4초/4.4초 모두 공중 정지 없이 네비게이션 위 하단 스택에 정리되는 것 확인
- 날짜 상세/공유 UX:
  - 날짜 상세 미리보기는 export와 동일한 1290 x 2200 비율 사용
  - 사진 저장은 저해상도 preview 캐시가 아니라 full-resolution export를 매번 렌더링
  - iPhone SE 크기 시트에서 제목, 공유, 저장, 삭제 버튼이 safe area 아래에 완전히 표시되는 것 확인
  - iPad 공유 시트 안정성을 위해 `UIActivityViewController` popover anchor 지정
  - iPad Air 11-inch 크기에서 날짜 상세 시트와 export 비율 미리보기가 깨지지 않는 것 확인
- 카메라/선택 UX:
  - 카메라 버튼은 `UIImagePickerController.SourceType.camera`로 명시 고정
  - 시뮬레이터/카메라 미지원 환경은 카메라 시트 대신 앨범 사용 안내 메시지 표시
  - AI 분석 중 화면의 원본 이미지 프리뷰와 진행 문구가 iPhone SE 폭 안에서 잘림 없이 표시되는 것 확인
  - 스티커 후보가 7개 이상 나와도 선택 화면에서 같은 위치에 겹치지 않도록 상위 6개로 제한
  - 접근성 큰 글자에서 Add 플로우 picking/selection/analyzing 화면이 잘림 없이 표시되는 것 확인
  - Add 플로우 접근성 캡처: `daystack-a11y-add-picking-fixed.png`, `daystack-a11y-add-selection-fixed.png`, `daystack-a11y-add-analyzing-fixed.png`
- Release 첫 실행:
  - iPhone SE 크기 시뮬레이터에 Release 앱을 새 설치 후 데모/스트레스 데이터 없이 빈 Today 화면으로 진입 확인
  - 첫 화면 캡처: `daystack-release-fresh-current.png`, `daystack-release-fresh-latest.png`, `daystack-release-fresh-after-a11yfix.png`
- 사진 저장:
  - Debug 시뮬레이터에서 `PHPhotoLibrary` add-only 권한을 부여한 뒤 실제 `PhotoLibrarySaver.save` 경로가 `success dayKey=2026-06-16`으로 완료되는 것 확인
  - Debug 전용 자동 저장 검증 플래그와 결과 파일 문자열은 Release/archive 바이너리에서 미검출
- 설정 화면:
  - iPhone SE 크기 시뮬레이터에서 설정 시트의 버전 행 `1.0 (1)`과 개인정보 문구가 잘림 없이 표시되는 것 확인
  - 시트 상단 safe area와 접근성 큰 글자 상태에서 헤더/행 텍스트가 잘리지 않는 것 확인
  - 설정 화면 캡처: `daystack-settings-version-se.png`, `daystack-settings-header-normal-2.png`, `daystack-a11y-settings-header-2.png`
- 개인정보 매니페스트:
  - `NSPrivacyTracking`: `false`
  - `NSPrivacyCollectedDataTypes`: empty
  - `NSPrivacyAccessedAPITypes`: `NSPrivacyAccessedAPICategorySystemBootTime`
  - reason: `35F9.1`
  - `PrivacyInfo.xcprivacy` lint 통과
- 에셋 메타데이터:
  - Asset catalog `Contents.json` 파일 JSON validation 통과
  - AppIcon 원본: 1024 x 1024 PNG
  - 앱 배경 에셋: `AppPaperBackground.png` 1290 x 2796, `TodayCanvasPaper.png` 1290 x 2200
- `xcodebuild -project DayStack.xcodeproj -scheme DayStack -configuration Debug -destination 'platform=iOS Simulator,id=F9B06B9A-4D9E-454F-B5E4-8BA59E25F67B' build`
- `xcodebuild -project DayStack.xcodeproj -scheme DayStack -configuration Debug -destination 'platform=iOS Simulator,id=F9B06B9A-4D9E-454F-B5E4-8BA59E25F67B' analyze`
- `xcodebuild -project DayStack.xcodeproj -scheme DayStack -configuration Release -destination 'platform=iOS Simulator,id=F9B06B9A-4D9E-454F-B5E4-8BA59E25F67B' build`
- `xcodebuild -project DayStack.xcodeproj -scheme DayStack -destination 'generic/platform=iOS' -configuration Release CODE_SIGNING_ALLOWED=NO build`
- `xcodebuild -project DayStack.xcodeproj -scheme DayStack -configuration Release -destination 'generic/platform=iOS' -archivePath build/DayStack.xcarchive archive`
- Archive 결과:
  - `build/DayStack.xcarchive`: 67 MB
  - `build/DayStack.xcarchive/Products/Applications/DayStack.app`: 62 MB
  - 최신 archive 산출물 직접 검사 기준 앱 번들 파일 수: 25
  - Bundle ID: `com.mingjam.DayStack`
  - Version: `1.0`
  - Build: `1`
  - AppIcon: 1024 x 1024
  - 권한 문구: camera, motion, photo library read, photo library add usage description 포함
  - Core ML 모델 포함: `DeepLabV3.mlmodelc`, `YOLO11nSeg.mlmodelc`, `DETRResnet50SemanticSegmentationF16P8.mlmodelc`
  - HTML/PDF 제출 자료, 디버그 스크린샷, 원본 `.pt` 모델은 앱 번들에 포함되지 않음
  - Release/archive 바이너리에서 `daystackStartSettings`, `daystackStressStickerCount`, `daystackStartAISample`, `daystackDebugExtraction` 등 테스트 플래그 문자열 미검출
- 네트워크/서버 전송:
  - 앱 소스에서 `URLSession`, `Alamofire`, `NWConnection`, `http://`, `https://` 사용 흔적 없음
  - App Store 설명의 서버 전송 없음/온디바이스 처리 문구와 구현 일치
- PDF 결과:
  - `daystack-coreml-plan.pdf`: 8 pages
  - `daystack-presentation.pdf`: 12 pages
- 최신 물리 스트레스 화면 캡처:
  - final 40개 스티커: `daystack-physics-final-40-t14.png`, `daystack-physics-final-40-t44.png`
  - optimized 40개 스티커: `daystack-physics-optimized-40-t02.png`, `daystack-physics-optimized-40-t10.png`, `daystack-physics-optimized-40-t30.png`
  - Add 플로우 접근성: `daystack-a11y-add-picking-fixed.png`, `daystack-a11y-add-selection-fixed.png`, `daystack-a11y-add-analyzing-fixed.png`
  - lower-floor 40개 스티커: `daystack-physics-lowerfloor-40-t07.png`, `daystack-physics-lowerfloor-40-t14.png`, `daystack-physics-lowerfloor-40-t24.png`, `daystack-physics-lowerfloor-40-t44.png`
  - latest visual drop 40개 스티커: `daystack-physics-visualdrop-40-latest-2s.png`, `daystack-physics-visualdrop-40-latest-4s.png`
  - visual drop 40개 스티커: `daystack-physics-visualdrop-40-2s.png`, `daystack-physics-visualdrop-40-4s.png`
  - AI 자동 추가 분석/오늘 화면: `daystack-ai-autodrop-analyzing-width-fixed-2s.png`, `daystack-ai-autodrop-width-fixed-8s.png`, `daystack-visualdrop-autodrop-8s.png`, `daystack-visualdrop-autodrop-11s.png`
  - latest tuned 40개 스티커: `daystack-physics-tuned-40-raised-1s.png`, `daystack-physics-tuned-40-raised-4s.png`
  - adaptive physics 40개 스티커: `daystack-adaptive-physics-40-1s.png`, `daystack-adaptive-physics-40-4s.png`
  - compact body 6개 스티커: `daystack-physics-compactbody-6-15s.png`
  - compact body 40개 스티커: `daystack-physics-compactbody-40-2s.png`, `daystack-physics-compactbody-40-4s.png`
  - 12개 스티커: `daystack-physics-fast-12-1s.png`, `daystack-physics-fast-12-3s.png`
  - 40개 스티커: `daystack-physics-fast-40-1s.png`, `daystack-physics-fast-40-3s.png`, `daystack-physics-fast-40-6s.png`
  - retune 40개 스티커: `daystack-physics-retuned-40-1s.png`, `daystack-physics-retuned-40-2s.png`, `daystack-physics-retuned-40-4s.png`
  - retune 80개 스티커: `daystack-physics-retuned-80-1s.png`, `daystack-physics-retuned-80-3s.png`, `daystack-physics-retuned-80-5s.png`
- 날짜 상세 화면 캡처:
  - `daystack-detail-safearea-export-ratio-se.png`
  - `daystack-ipad-day-detail-share-safe.png`
- 캘린더 compact 화면 캡처:
  - `daystack-calendar-se-compact-final.png`
  - `daystack-calendar-se-a11y-compact-final.png`
- 이전 40개 스티커 스트레스 화면 캡처:
  - `daystack-physics-tuned-40-1s.png`
  - `daystack-physics-tuned-40-4s.png`
  - `daystack-physics-tuned-40-7s.png`
- 앱 데이터 초기화 후 릴리즈 첫 화면 캡처:
  - `daystack-release-reset-after-physics.png`
  - `daystack-release-reset-after-fast-physics.png`
  - `daystack-release-empty-after-physics-retune.png`
  - `daystack-release-empty-after-candidate-cap.png`
  - `daystack-release-empty-after-compact-physics.png`
- 후보 선택 화면 캡처:
  - `daystack-selection-capped-candidates-se.png`

## 남은 실기기 확인

- 실제 iPhone 카메라 권한 팝업과 촬영 플로우
- 실제 iPhone CoreMotion 기울기 중력 감도
- 실제 iPhone에서 30개 이상 스티커 추가 시 FPS
- 사진 앱 저장 권한과 저장 완료 토스트
- App Store Connect 업로드용 서명, 팀, 프로비저닝 프로필
