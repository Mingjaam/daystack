# DayStack

Core ML 모델을 앱에 내장해서 사진 속 객체를 스티커로 만들고, 오늘의 캘린더 캔버스에 물리 효과로 쌓아가는 iOS 앱 프로젝트입니다.

## 핵심 방향

- 플랫폼: iOS 앱
- AI 방식: 서버 AI 없이 Core ML 모델을 앱에 내장
- AI 기능: 사진 속 객체 탐지 + 전경/클래스 마스크 추출 + 후처리 분리
- 재미 요소: 스티커가 중력/기울기/드래그에 반응하는 오늘의 캔버스
- 디자인 톤: 깔끔하고 귀여운 iOS 감성, 연한 핑크 글래스 내비게이션, 흰색 스티커 테두리

## 폴더 구성

- `daystack-coreml-plan.html`: 제출용 기획서 HTML
- `daystack-coreml-plan.pdf`: 제출용 기획서 PDF
- `daystack-presentation.html`: 발표용 슬라이드 HTML
- `daystack-presentation.pdf`: 발표용 슬라이드 PDF
- `daystack-app-intro.html`: 별도 앱 소개 사이트
- `ppt-outline.md`: PPT/PDF 제작용 슬라이드 구성안 원본
- `submission-checklist.md`: 과제 제출 체크리스트
- `app-store-submission.md`: App Store 제출 메타데이터/심사 노트 초안
- `assets/daystack-app-concept-pink-nav.png`: 현재 앱 화면 콘셉트 이미지

## 구현 기술

- SwiftUI: 앱 화면과 상태 관리
- Core ML: 앱 내장 객체 세그멘테이션 모델 실행
- Vision: Apple 전경 인스턴스 마스크로 Core ML 결과 보조
- Core Image: 마스크 후처리, 흰색 스티커 테두리 생성
- SpriteKit: 스티커 물리 효과, 충돌, 드래그
- CoreMotion: 휴대폰 기울기에 따른 중력 방향 변경
- JSON/FileManager: 하루 기록과 스티커 PNG 저장

## 현재 앱 구현 상태

- Xcode 프로젝트: `DayStack.xcodeproj`
- 최소 지원 버전: iOS 17.0
- 검증 시뮬레이터: iOS 26.4 iPhone 17e, iPhone SE 3rd-size test device
- 앱 내장 모델:
  - `DayStack/Models/DETRResnet50SemanticSegmentationF16P8.mlpackage`
  - `DayStack/Models/DeepLabV3.mlmodel`
  - `DayStack/Models/YOLO11nSeg.mlpackage`
- 배경/아이콘 에셋: `DayStack/Assets.xcassets`
- 개인정보 매니페스트: `DayStack/PrivacyInfo.xcprivacy`
  - tracking/data collection 없음
  - SpriteKit 타이밍 측정용 `NSPrivacyAccessedAPICategorySystemBootTime` reason `35F9.1` 선언
- 주요 구현 기능:
  - Today 물리 캔버스
  - 하단 2탭 네비게이션
  - 플로팅 `+` 버튼
  - 카메라/앨범 사진 입력
  - 카메라 버튼은 카메라 소스만 열도록 고정하고, 카메라 미지원 환경은 앨범 사용 안내
  - DETR/Core ML + Vision + adaptive HSV 후처리 기반 스티커 후보 생성
  - 흰색 외곽선 스티커 렌더링
  - 스티커 후보는 선택 화면에 겹치지 않도록 신뢰도 상위 6개까지 표시 후 오늘에 추가
  - 드래그, 충돌, 기울기 중력, 햅틱 피드백
  - 대량 스티커에서도 프레임 드랍을 줄이기 위한 dynamic body 제한, 저비용 visual drop, 빠른 freeze, compact collision body, frozen collider budget, 프레임 압박 시 adaptive load shedding
  - 스티커 추가 직후 미래 createdAt 간격을 짧게 유지하고 visual drop을 빠르게 정적화해 공중 대기 시간을 줄임
  - 스티커 물리 바닥선을 하단 네비게이션 위쪽으로 보정해 버튼 영역과 겹치지 않는 하단 스택 유지
  - 시작 시 저장된 기록과 PNG 파일을 대조해 누락 레코드와 고아 파일 정리
  - 캘린더 미리보기
  - 날짜 상세 보기, 공유 이미지 생성, 사진 저장, 날짜 삭제
  - 날짜 상세 미리보기/공유/저장은 동일한 1290 x 2200 export 비율을 사용하고, 저장은 항상 full-resolution export를 다시 렌더링
  - iPad 공유 시트 안정성을 위한 `UIActivityViewController` popover anchor 지정

## 빌드 확인 명령

```bash
xcodebuild -project DayStack.xcodeproj -scheme DayStack -configuration Debug -destination 'platform=iOS Simulator,id=F9B06B9A-4D9E-454F-B5E4-8BA59E25F67B' build
xcodebuild -project DayStack.xcodeproj -scheme DayStack -configuration Debug -destination 'platform=iOS Simulator,id=F9B06B9A-4D9E-454F-B5E4-8BA59E25F67B' analyze
xcodebuild -project DayStack.xcodeproj -scheme DayStack -configuration Release -destination 'platform=iOS Simulator,id=F9B06B9A-4D9E-454F-B5E4-8BA59E25F67B' build
xcodebuild -project DayStack.xcodeproj -scheme DayStack -destination 'generic/platform=iOS' -configuration Release CODE_SIGNING_ALLOWED=NO build
xcodebuild -project DayStack.xcodeproj -scheme DayStack -configuration Release -destination 'generic/platform=iOS' -archivePath build/DayStack.xcarchive archive
```

## 검증 스크린샷

- `daystack-simulator-today-6.png`
- `daystack-simulator-calendar.png`
- `daystack-simulator-sticker-selection.png`
- `daystack-simulator-ai-sample-detr-adaptive-2.png`
- `daystack-simulator-add.png`
- `daystack-simulator-day-detail-2.png`
- `daystack-physics-fast-12-1s.png`
- `daystack-physics-fast-40-3s.png`
- `daystack-physics-fast-40-6s.png`
- `daystack-physics-retuned-40-1s.png`
- `daystack-physics-retuned-40-2s.png`
- `daystack-physics-retuned-80-3s.png`
- `daystack-release-empty-after-physics-retune.png`
- `daystack-selection-capped-candidates-se.png`
- `daystack-release-empty-after-candidate-cap.png`
- `daystack-physics-compactbody-40-2s.png`
- `daystack-physics-compactbody-40-4s.png`
- `daystack-physics-compactbody-6-15s.png`
- `daystack-detail-safearea-export-ratio-se.png`
- `daystack-ipad-day-detail-share-safe.png`
- `daystack-release-empty-after-compact-physics.png`
- `daystack-adaptive-physics-40-1s.png`
- `daystack-adaptive-physics-40-4s.png`
- `daystack-release-fresh-current.png`
- `daystack-release-fresh-latest.png`
- `daystack-release-fresh-after-a11yfix.png`
- `daystack-physics-tuned-40-raised-1s.png`
- `daystack-physics-tuned-40-raised-4s.png`
- `daystack-settings-version-se.png`
- `daystack-settings-header-normal-2.png`
- `daystack-a11y-settings-header-2.png`
- `daystack-a11y-add-picking-fixed.png`
- `daystack-a11y-add-selection-fixed.png`
- `daystack-a11y-add-analyzing-fixed.png`
- `daystack-physics-visualdrop-40-2s.png`
- `daystack-physics-visualdrop-40-4s.png`
- `daystack-physics-visualdrop-40-latest-2s.png`
- `daystack-physics-visualdrop-40-latest-4s.png`
- `daystack-physics-final-40-t14.png`
- `daystack-physics-final-40-t44.png`
- `daystack-physics-optimized-40-t02.png`
- `daystack-physics-optimized-40-t10.png`
- `daystack-physics-optimized-40-t30.png`
- `daystack-calendar-se-compact-final.png`
- `daystack-calendar-se-a11y-compact-final.png`
- `daystack-visualdrop-autodrop-8s.png`
- `daystack-ai-autodrop-analyzing-width-fixed-2s.png`
- `daystack-ai-autodrop-width-fixed-8s.png`
