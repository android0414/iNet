<div align="center">

<img src="docs/design/app-icon.png" width="160" alt="iNet icon" />

# iNet

### 네이티브 macOS 패킷 캡처 및 네트워크 디버깅 프록시

**SwiftUI 네이티브 구현, MCP 서버와 플러그인 시스템 내장**

**무료 및 오픈소스**

> 캡처 / HTTPS 복호화 / Mock / 브레이크포인트 / 대역폭 제한을 한 곳에서. 내장 MCP로 Claude Code, Codex 같은 에이전트가 캡처 데이터를 직접 읽고 쓰며 파라미터 스위치·멀티 케이스 순환·복합 시나리오를 구성합니다. 플러그인 시스템은 내장 Swift와 외부 프로세스 두 가지 확장 방식을 지원합니다.

[![Platform](https://img.shields.io/badge/Platform-macOS%2014%2B-000000?logo=apple&logoColor=white)](https://www.apple.com/macos/)
[![Language](https://img.shields.io/badge/Language-Swift%205.10-F05138?logo=swift&logoColor=white)](https://swift.org)
[![UI](https://img.shields.io/badge/UI-SwiftUI%20%2B%20AppKit-2F73BD)](https://developer.apple.com/swiftui/)
[![Version](https://img.shields.io/badge/Version-0.3.55-blue)](https://github.com/android0414/iNet)
[![Free & Open Source](https://img.shields.io/badge/Free%20%26%20Open%20Source-2EA44F?logo=opensourceinitiative&logoColor=white)](./LICENSE)
[![Tests](https://img.shields.io/badge/Tests-138%20passing-brightgreen)](https://github.com/android0414/iNet)

[中文](./README.md) · [English](./README.en.md) · [日本語](./README.ja.md) · **한국어** · [Deutsch](./README.de.md) · [Français](./README.fr.md)

[사용 설명](docs/使用说明.md) · [스펙 문서](docs/说明文档.md) · [아키텍처](docs/架构文档.md) · [MCP 가이드](docs/mcp-mock.md) · [플러그인 SDK](docs/plugin-sdk.md)

</div>

---

## iNet이란

iNet은 macOS 개발자를 위한 **로컬 네트워크 디버깅 프록시**입니다. 트래픽 캡처, HTTPS 중간자 복호화, 요청/응답 분석, 로컬/원격 매핑, Mock 데이터, 브레이크포인트, 요청 재전송, 플러그인 확장을 한 창에서 처리할 수 있습니다. 또한 **내장 MCP 서버**를 통해 Claude Code, Codex 등의 에이전트가 캡처 데이터를 직접 읽고 Mock 데이터를 생성·전환할 수 있습니다.

- 🖥 **네이티브 경험**：SwiftUI + AppKit, Electron 없음, 서드파티 런타임 의존성 없음
- 🆓 **무료 및 오픈소스**：MIT 라이선스, 완전 무료, 인앱 결제·구독·계정 없음, 소스와 설치 파일 모두 공개
- 🧭 **드래그 가능한 워크벤치**：3펜 + 드래그 가능한 인스펙터, 기본 비율 21.6% / 25.7% / 52.7%
- 🔒 **HTTPS MITM 복호화**：루트 CA 자동 생성, 호스트별 동적 사이트 인증서 발급, 앱 내 QR 코드로 휴대폰 인증서 설치
- 📱 **휴대폰 캡처 바로 사용**：기본 수신 `0.0.0.0:9090`, IP와 포트만 입력하면 캡처 시작. HTTP는 인증서 불필요
- 🧪 **완전한 디버깅 도구**：Map Local / Map Remote / 네트워크 조건 / 브레이크포인트 / Compose & Replay / HAR 가져오기·내보내기
- 🤖 **MCP × Mock**：내장 Streamable HTTP MCP 서버, 에이전트가 캡처 검색·2파일 내보내기·파라미터 스위치/순환/시나리오 설정 가능
- 🔌 **듀얼 트랙 플러그인 시스템**：내장 Swift 플러그인 + 외부 프로세스 플러그인(`plugin.json` + stdin/stdout JSON), 예제와 템플릿 원클릭 설치
- 🎨 **다크 / 시스템 설정 따르기**：기본 다크 모드, 행 번호·접기·검색·JSONPath를 지원하는 JSON 코드 뷰

---

## 화면 미리보기

| 워크벤치(다크) | 워크벤치(라이트) |
| --- | --- |
| ![Dark](docs/design/ui-mockup.png) | ![Light](docs/design/ui-mockup-light.png) |

| 요청 / 응답 인스펙터 | JSON 코드 뷰 |
| --- | --- |
| ![Detail](docs/design/detail-summary.png) | ![JSON](docs/design/json-body-editor.png) |

| 플러그인 센터와 MCP | MCP 가이드 | 플러그인 확장 가이드 |
| --- | --- | --- |
| ![Plugins](docs/design/mcp-plugin.png) | ![MCP Guide](docs/design/mcp-guide.png) | ![Plugin Guide](docs/design/plugin-extension-guide.png) |

전체 36장 스크린샷은 [`docs/design/`](docs/design/)에 있습니다.

---

## 기능

### 프록시와 캡처

- 로컬 HTTP/HTTPS 프록시, 기본 LAN 수신 `0.0.0.0:9090`, `127.0.0.1` 또는 사용자 정의 포트로 변경 가능(도구 → 프록시 포트 변경… 실행 중 전환)
- HTTPS MITM：첫 실행 시 PacketLens Root CA 생성, CONNECT 호스트별 동적 사이트 인증서 발급
- 업스트림 TLS는 시스템 신뢰 체인으로 검증(**서버 인증서 검증을 끄지 않음**)
- HTTP/1.1 지속 연결 및 업스트림 연결 재사용
- 스트리밍 본문 전달：`Content-Length` / `Chunked` / `Connection-Close`, 미리보기 상한(기본 512 KB)
- gzip / deflate 자동 압축 해제(표시 및 플러그인 입력용)
- CONNECT 터널 패스스루 및 SSL 우회 목록(`*.example.com` 등)
- WebSocket 핸드셰이크 캡처와 101 이후 양방향 바이트 전달
- `lsof`로 클라이언트 앱 식별, 클라이언트 주소 및 업스트림 IP 기록
- 앱, 도메인/IP, 경로, 콘텐츠 타입, 상태 코드 다차원 필터

### 워크벤치와 인스펙터

- 드래그 가능한 3펜 레이아웃：사이드바 / 요청 목록 + 선택 요약 / 상세 인스펙터
- 호스트별 그룹화, 열：상태 점 · ID · 경로 · 클라이언트 · 메서드 · 상태 · 응답 · 시간 · 지속시간 · Request · Response
- 열 헤더 클릭 정렬(기본 최신순). 경로 열은 path만 표시하고 폭에 맞춰 조정, 좁을 때 가로 스크롤
- **최신 요청 자동 선택**：수동 선택 전까지 최신 요청을 따라가고, 선택 시 고정, 지우기/필터/삭제 후 다시 따라감
- **다중 선택 및 일괄 작업**：`⌘` 클릭, `Shift` 연속 선택, `⌘A` 전체 선택, `⌘⌫` 삭제, `Esc` 해제, 우클릭으로 내보내기/삭제
- 선택 요약：메서드/상태/스킴 배지, 호스트:포트, URL, 빠른 작업, 지속시간/크기/클라이언트/IP 칩과 필드 그리드
- Request 인스펙터：`Header` / `Query` / `Body` / `Form` / `Raw` / `TreeView` / `Summary` / `Comment`
- Response 인스펙터 기본 **Body**, `Header` / `Raw` / `TreeView` / `Summary` 전환 가능
- 폼과 multipart 본문은 표준 경계 형식으로 표시, TreeView는 폼 타입을 키-값 표로 전환
- **JSON 코드 뷰**：행 번호, 구문 강조, 기본 전체 펼침, 접기, 점진 렌더링, 여러 줄 자유 선택과 `⌘C` 복사, 필드/값 검색과 이동, 하단 실시간 JSONPath 바
- 키-값 표와 TreeView는 우클릭으로 키/값 복사, 객체/배열은 하위 트리 JSON 복사
- 사이드바 「고정」에서 호스트/IP 및 URL 고정 가능. 고정 URL은 독립 항목으로 표시하고 하위 경로는 기본 접힘
- 사이드바 하단 도메인/IP 필터는 도메인, IPv4/IPv6, 포트, 전체 URL 지원
- Compose & Replay：메서드와 URL, Header/Query/Body/Form/Raw 양방향 동기화, 템플릿 메뉴, `⌘↩` 전송

### 매핑, Mock, 브레이크포인트

- **Map Local**：파일 / HTTP 메시지 / 디렉터리 / 인라인 본문. 디렉터리 매핑은 `..`, URL 인코딩 경로 이탈, 심볼릭 링크 이탈 거부
- **Map Remote**：스킴, 호스트, 포트, 경로, 쿼리 재작성. 기본 Host 재작성, 원래 Host 헤더 유지 옵션 제공
- **네트워크 조건**：100% 패킷 손실, 나쁨/느림/중간 네트워크, 2G/3G/4G/Wi-Fi 프리셋과 사용자 지정 대역폭·지연·손실률
- **브레이크포인트**：Request / Response 단계, 와일드카드 매칭, 요청/응답 편집, `Continue ⌘.` / `Abort ⌘\` / `Execute ⌘↩`
- **HAR 가져오기·내보내기**：전체/다중 선택/경로 범위 내보내기, HAR 1.2 파서 내장으로 iNet 및 Chrome / Safari / Charles 등 일반 형식 호환. `.har` 문서 타입 등록으로 Finder 「다음으로 열기」에서 iNet으로 바로 열기

### MCP (Model Context Protocol)

내장 `MCP Server` 플러그인이 `http://127.0.0.1:9100/mcp`에서 Streamable HTTP MCP 서비스를 제공합니다.

| 분류 | 도구 |
| --- | --- |
| 캡처 데이터(4) | `capture_search`, `capture_stats`, `capture_get`, `capture_export` |
| Mock 설정(17) | `mock_status`, `mock_get_config`, `mock_set_enabled`, `mock_import_config`, `mock_upsert_endpoint`, `mock_delete_endpoint`, `mock_set_endpoint_enabled`, `mock_set_selection`, `mock_upsert_case`, `mock_delete_case`, `mock_upsert_parameter_route`, `mock_delete_parameter_route`, `mock_upsert_scenario`, `mock_activate_scenario`, `mock_delete_scenario`, `mock_reset_cycle`, `mock_preview_match` |

- 에이전트가 규칙으로 검색하고 전체 요청/응답을 읽으며 `request.txt` + `response.txt`를 「번호_날짜 / 엔드포인트 경로」로 내보내고 MCP Resources로 다시 읽을 수 있습니다
- Mock의 세 가지 대표 사용법：**파라미터 스위치로 신·구 데이터 전환**, **멀티 케이스 고정/순환/랜덤/조건**, **복합 시나리오**(여러 엔드포인트를 함께 Mock)
- `127.0.0.1`만 수신하며 플러그인 활성화와 연동. 포트는 `PACKETLENS_MCP_PORT`로 변경 가능

연결 예시：

```bash
# Claude Code
claude mcp add --transport http inet http://127.0.0.1:9100/mcp
```

```json
{
  "mcpServers": {
    "inet": { "type": "http", "url": "http://127.0.0.1:9100/mcp" }
  }
}
```

### 플러그인 시스템

| 종류 | 연동 방식 | 적합한 용도 |
| --- | --- | --- |
| 내장 Swift 플러그인 | `PacketLensPlugin` 구현 후 `BuiltinPluginCatalog`에 등록 | 고성능, 코어 기능 접근 |
| 외부 프로세스 플러그인 | `Plugins/<name>/plugin.json` + 실행 파일, stdin/stdout JSON | 재컴파일 없이 빠른 반복 |

- 내장 플러그인：MCP Server, 성능 및 상태 검사, 민감 정보 탐지, 보안 응답 헤더 감사
- 외부 프로토콜：`flow.completed` 이벤트 → stdout으로 `annotations` JSON 반환, 타임아웃 5초, 출력 상한 1 MB
- 플러그인 센터 「플러그인 추가」：폴더에서 설치, 예제 `json-audit` 설치, `my-plugin` 템플릿 생성, 플러그인 디렉터리 열기
- 플러그인 센터에 「MCP 사용 설명과 예시」, 「플러그인 확장: 내장 및 외부」 두 개의 전용 가이드 창이 있으며 예시를 원클릭 복사 가능

---

## 설치

### DMG 다운로드(권장)

1. [`releases/0.3.55/`](releases/0.3.55/)에서 `iNet-0.3.55.dmg` 다운로드(저장소 루트의 동일 설치 파일도 사용 가능)
2. 열고 **iNet.app**을 **Applications**로 드래그
3. 첫 실행이 Gatekeeper에 차단되면：**시스템 설정 → 개인정보 보호 및 보안 → 확인 없이 열기**

### 소스에서 빌드

macOS 14 이상과 Xcode Command Line Tools(Swift 5.10+)가 필요합니다.

```bash
git clone https://github.com/android0414/iNet.git
cd iNet

make build          # 디버그 빌드
make test           # 전체 테스트 실행(138개)
make app            # dist/iNet.app 생성
make dmg            # dist/iNet-<version>.dmg 생성
```

---

## 빠른 시작

1. **시작**：iNet을 열면 다크 테마로 시작하고 LAN 수신(`0.0.0.0:9090`)과 캡처를 자동으로 시작합니다
2. **Mac 트래픽 캡처**：툴바의 네트워크 아이콘으로 시스템 프록시 활성화(또는 클라이언트 프록시를 `127.0.0.1:9090`으로 설정)
3. **HTTPS 캡처**：툴바의 방패 → 「루트 인증서 설치 및 신뢰」
4. **휴대폰 캡처**：같은 Wi-Fi에 연결하고 상태 캡슐에 표시된 `IP:9090`을 Wi-Fi 프록시에 입력. HTTPS는 `http://<IP>:9090/ssl`로 접속해 인증서 다운로드
5. **Mock 설정**：도구 → 플러그인 센터 → Mock 응답 활성화, 또는 MCP로 에이전트가 설정
6. **플러그인 확장**：플러그인 센터 → 플러그인 추가 → 폴더에서 설치 / 템플릿 생성 / 예제 설치

---

## 문서

| 문서 | 내용 |
| --- | --- |
| [사용 설명](docs/使用说明.md) | 사용 설명서：설치, 캡처, 다중 선택, HAR, 매핑, 브레이크포인트, 휴대폰, MCP, 플러그인 |
| [스펙 문서](docs/说明文档.md) | 제품 포지셔닝, 기능 스펙, 보안 경계, 알려진 제한 |
| [아키텍처](docs/架构文档.md) | 레이어 구조, 모듈 책임, 동시성 모델, 데이터 흐름, 확장 메커니즘, 빌드와 릴리스 |
| [설계 문서](docs/design.md) | 버전별 구현 범위와 변경 이력 |
| [MCP 가이드](docs/mcp-mock.md) | MCP 도구 목록, 필터 규칙, 전체 Mock 예시 |
| [플러그인 SDK](docs/plugin-sdk.md) | 외부 플러그인 API v1, 내장 플러그인 개발과 예시 |
| [휴대폰 캡처](docs/mobile-capture.md) | LAN 캡처, iOS / Android 인증서 설정과 문제 해결 |
| [네트워크 조건](docs/network-conditions.md) | 대역폭 제한 프리셋과 사용자 지정 파라미터 |
| [브레이크포인트](docs/breakpoints.md) | 브레이크포인트 규칙, 창, 동작 설명 |
| [UI 스크린샷](docs/design/) | 오프스크린 렌더링 스크린샷 36장 |

> 상세 문서는 주로 중국어로 작성되어 있습니다. 이 페이지와 저장소 메타데이터는 다국어로 제공됩니다.

---

## 기술 스택

| 영역 | 기술 |
| --- | --- |
| 언어 | Swift 5.10(Swift Package Manager) |
| UI | SwiftUI + AppKit(`NSTextView`, `NSSplitView`, `NSWindow`) |
| 네트워킹 | POSIX 소켓, SecureTransport, 자체 HTTP/1.1 파서 |
| 동시성 | GCD, Swift Concurrency, Combine, Actor |
| MCP | 자체 Streamable HTTP + JSON-RPC 2.0 서버(서드파티 의존성 없음) |
| 테스트 | Swift Testing(138개 / 23개 스위트) |

저장소 구조：

```text
Sources/
├── PacketLensCore/              # 코어 라이브러리(프록시, TLS, 매핑, Mock, MCP, 내보내기, 모델)
├── PacketLensBuiltinPlugins/    # 내장 플러그인
└── PacketLensApp/               # SwiftUI / AppKit UI와 AppModel
Tests/PacketLensCoreTests/       # 단위 및 통합 테스트
plugin-examples/json-audit/      # 외부 플러그인 예제
scripts/                         # 패키징, 테스트, 스크린샷 생성
docs/                            # 문서와 스크린샷
```

---

## 현재 제한

- macOS 14 이상(arm64)만 지원
- 휴대폰 LAN 캡처는 IPv4만 지원. Android 7 이상 일부 앱은 사용자 CA를 기본적으로 신뢰하지 않음
- 복호화하지 않은 CONNECT 터널은 대상과 바이트 수만 기록
- WebSocket은 핸드셰이크만 캡처하며 프레임 구조 분석은 미구현
- HTTP/2 프레임 단위 분석과 스크립트 기반 응답 재작성은 미구현
- 외부 플러그인은 사용자 권한으로 샌드박스 없이 실행되므로 신뢰할 수 있는 플러그인만 설치하세요

---

## 기여

Issue와 PR을 환영합니다!

1. 저장소를 포크하고 기능 브랜치 생성
2. 제출 전 `make test` 실행(138개 테스트 모두 통과)
3. UI를 변경했다면 `./scripts/generate-design-shots.sh`로 스크린샷 갱신
4. 변경 동기와 검증 방법을 작성해 PR 제출

---

## 작성자

| 항목 | 정보 |
| --- | --- |
| 이름 | 王文旭（Wang Wenxu） |
| 국적 | 중국 |
| 이메일 | [wwx2mail@163.com](mailto:wwx2mail@163.com) |
| 저장소 | [android0414/iNet](https://github.com/android0414/iNet) |

---

## 라이선스

본 프로젝트는 [MIT License](./LICENSE)로 **무료 및 오픈소스** 공개됩니다：

- Copyright (c) 2026 王文旭 (Wang Wenxu)
- 저작권 표시와 본 허가 표시를 유지하면 사용, 수정, 배포, 상업적 이용이 가능합니다

---

## 감사

- 아이콘 및 브랜드：iNet
- 모든 기여자와 사용자에게 감사드립니다
