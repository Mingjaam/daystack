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
- Core ML: 앱 내장 세그멘테이션 모델(YOLO11n-Seg, DETR, DeepLabV3, SAM 2.1 Tiny) 실행
- Vision: Apple 전경 인스턴스 마스크(`VNGenerateForegroundInstanceMaskRequest`)로 Core ML 결과 보조 및 폴백
- Core Image: 마스크 후처리, 흰색 스티커 테두리 생성
- SpriteKit: 스티커 물리 효과, 충돌, 드래그
- CoreMotion: 휴대폰 기울기에 따른 중력 방향 변경
- JSON/FileManager: 하루 기록과 스티커 PNG 저장

## AI 파이프라인

모든 추론은 서버 전송 없이 기기 안에서 Core ML / Vision으로 실행됩니다. 스티커 후보는 두 경로로 만들어집니다.

### 1. 자동 추출 (`StickerExtractionService`)

사진을 넣으면 여러 추출기를 앙상블해 후보를 뽑습니다.

1. **1차(병렬 실행)** — 세 추출기를 동시에 돌려 결과를 합칩니다.
   - **YOLO11n-Seg** (`YOLOSegmentationStickerExtractor`): 주력. 640×640 입력, COCO 80클래스 탐지 + 32개 프로토타입 마스크 계수로 인스턴스 마스크 복원. `minimumConfidence 0.42`, IOU 0.48 NMS, 작은 구멍 메우기(flood fill) 후처리.
   - **Adaptive HSV** (`AdaptiveForegroundStickerExtractor`): 모델이 모르는 물체용. 테두리 배경색 추정 → 여러 임계값으로 전경 마스크를 만들고 erode/dilate·연결요소 분석으로 안정적인 덩어리만 선택.
   - **Vision 전경 분리** (`VisionForegroundStickerExtractor`, iOS 17+): `VNGenerateForegroundInstanceMaskRequest`로 라벨 없이 전경 인스턴스를 통째로 분리.
2. **병합** (`mergeEnsemble`): 박스 IOU > 0.45로 겹치는 후보는 품질 점수가 높은 것만 남김.
3. **폴백** — 병합 결과가 2개 미만일 때만 실행.
   - **DETR-ResNet50 시맨틱 세그멘테이션** (`DETRStickerExtractor`): 448×448 입력, 클래스맵 → 연결요소 분리.
   - **DeepLabV3** (`DeepLabStickerExtractor`): 513×513 입력, Pascal VOC 21클래스 시맨틱 세그멘테이션.
4. **후처리** (`postProcess`): `confidence ≥ 0.40`, 면적비 0.4%~45%, 종횡비 ≤ 6:1 필터 → 품질 점수(신뢰도 + 크기 보너스 + 중앙 근접 보너스) 순으로 정렬해 상위 8개.

> 참고: 각 추출기의 `ignoredLabels`(무시 목록)는 비워 둔 상태라 사람·가구·차량 등도 후보로 올라옵니다. DETR은 무효 인덱스(`"--"`), DeepLabV3는 `"background"`만 제외합니다.

### 2. 수동 탭 선택 (`ManualStickerSelectionService`)

자동 후보가 마음에 안 들 때, 사용자가 사진의 한 점을 탭하면 그 지점 물체만 오려냅니다. 아래 순서로 시도하며 실패 시 다음 단계로 폴백합니다.

1. **SAM 2.1 Tiny** (`SAMPointStickerExtractor`) — 주력. 3개 모델을 순차 실행하는 point-prompt 세그멘테이션.
   - 이미지 인코더(`SAM2_1TinyImageEncoderFLOAT16`): 1024×1024 입력 → 이미지 임베딩.
   - 프롬프트 인코더(`SAM2_1TinyPromptEncoderFLOAT16`): 탭 좌표(1024 스케일)를 sparse/dense 임베딩으로.
   - 마스크 디코더(`SAM2_1TinyMaskDecoderFLOAT16`): 256×256 저해상도 마스크 3장 + 점수 출력 → 임계값 스윕과 탭 지점 포함 여부로 최적 마스크 선택.
   - `cpuAndGPU`로 먼저 실행하고 실패하면 `cpuOnly`로 재시도.
2. **Vision 포인트 폴백** (`VisionPointStickerExtractor`, iOS 17+): `VNGenerateForegroundInstanceMaskRequest`(CPU 전용)로 전경 인스턴스를 뽑고 탭 지점과 가장 가까운 것을 선택.
3. **Adaptive 포인트 폴백** (`AdaptivePointStickerExtractor`): HSV 자동 추출 결과 중 탭 지점을 포함하거나 가장 가까운 후보를 선택.

## 현재 앱 구현 상태

- Xcode 프로젝트: `DayStack.xcodeproj`
- 최소 지원 버전: iOS 17.0
- 검증 시뮬레이터: iOS 26.4 iPhone 17e, iPhone SE 3rd-size test device
- 앱 내장 모델:
  - `DayStack/Models/YOLO11nSeg.mlpackage` — 자동 추출 주력(인스턴스 세그멘테이션)
  - `DayStack/Models/DETRResnet50SemanticSegmentationF16P8.mlpackage` — 자동 추출 폴백(시맨틱 세그멘테이션)
  - `DayStack/Models/DeepLabV3.mlmodel` — 자동 추출 폴백(시맨틱 세그멘테이션)
  - `DayStack/Models/SAM2_1TinyImageEncoderFLOAT16.mlpackage` — 수동 탭 선택(이미지 인코더)
  - `DayStack/Models/SAM2_1TinyPromptEncoderFLOAT16.mlpackage` — 수동 탭 선택(프롬프트 인코더)
  - `DayStack/Models/SAM2_1TinyMaskDecoderFLOAT16.mlpackage` — 수동 탭 선택(마스크 디코더)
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
  - YOLO11n-Seg 주력 + Vision + adaptive HSV 앙상블, 부족 시 DETR/DeepLabV3 폴백으로 스티커 후보 자동 생성 (아래 "AI 파이프라인" 참고)
  - 마음에 드는 후보가 없으면 사진을 직접 탭해 SAM 2.1 Tiny로 그 지점 물체만 오려내는 수동 선택 지원
  - 흰색 외곽선 스티커 렌더링
  - 스티커 후보는 선택 화면에 겹치지 않도록 신뢰도 상위 8개까지 표시 후 오늘에 추가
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
