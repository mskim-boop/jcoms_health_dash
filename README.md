# JCOMS V2 요양병원 대시보드

Windows x64용 Flutter 데스크톱 앱입니다. 저장된 레이더 측정 CSV를 재생해 한 층씩 침상 12개(4×3)를 표시합니다. 호실 번호를 누르면 측정 통계가, 옆 톱니바퀴를 누르면 환자 등록·수정 창이 열립니다.

## 개발 환경과 실행

Flutter SDK(Dart 버전은 pubspec.yaml 참고), Visual Studio 2022의 C++ 데스크톱 개발 도구 및 Windows SDK가 필요합니다. PowerShell에서 프로젝트 루트를 열고 실행합니다.

```powershell
flutter doctor -v
flutter pub get
flutter analyze
flutter test
flutter run -d windows
```

실행에 필요한 환자 엑셀과 측정 CSV는 승인된 내부 경로에서 별도로 준비합니다. 실행 파일 옆의 `records/patient info.xlsx`와 `records/DATA/<호실>/<호실>-<침대번호>_*.csv`를 먼저 읽습니다. 개발용 기본 경로는 `lib/config/paths.dart`에 있습니다. 자동 테스트는 예시 데이터를 사용합니다.

## Windows 단일 EXE 만들기

프로젝트 루트의 두 단계 상위 폴더에 `patient info.xlsx`와 `DATA` 폴더를 준비한 후 PowerShell에서 실행합니다.

```powershell
flutter pub get
.\tools\build-portable.ps1
```

결과물은 프로젝트 루트의 `JCOMS-V2.exe`입니다. 패키징 시점의 환자 명단과 측정 기록을 내장하므로 소스 저장소에서 제외합니다. 실행하면 현재 Windows 계정의 `%LOCALAPPDATA%\JCOMS\Packages`에 앱이 풀립니다. 환자 배정, 전체 설정과 조치 로그는 `%LOCALAPPDATA%\Incare24V2`에 별도로 저장됩니다.

## 주요 코드

- `lib/state/dashboard_controller.dart`에서 재생, 침상 배정, 상태 집계, 알림 보류와 재확인을 관리합니다.
- `lib/widgets/dashboard_page.dart`와 `alert_side_panel.dart`에서 중앙 배너와 전체 층 알림을 표시합니다.
- `lib/models/monitor_settings.dart`와 `lib/widgets/global_settings_dialog.dart`에서 심박·호흡 범위 및 층별 침상을 설정합니다.
- `lib/services/`에서 엑셀·CSV를 읽고 설정 및 조치 로그를 저장합니다.
- `test/dashboard_v2_test.dart`에서 층별 표시, 침상 이동, 알림 처리와 설정 복원을 검증합니다.