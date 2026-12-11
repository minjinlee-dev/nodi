# Nodi

Claude Code가 허용을 물을 때, 화면 위 작은 여우가 말풍선으로 보여 주고 그 자리에서 허용/거부를 전달합니다. macOS 전용.

[English](README.md)

<img src="docs/screenshot.ko.png" width="449" alt="여우가 거부, 메모 추가, 허용, 항상 허용 버튼과 함께 허용 질문을 보여 주는 화면">

## 기능

- 버튼: **거부** / **메모 추가**(메모와 함께 거부) / **항상 허용**(Claude Code가 제안한 범위 그대로) / **허용**. 단축키는 없습니다.
- `rm`·`sudo`·`git push` 같은 명령과 `.env`·설정 파일 경로는 빨간 테두리로 알립니다(알림일 뿐, 자동으로 막지 않음).
- 요청이 여러 개면 ◀ ▶로 넘겨 보고, 남은 시간이 보입니다.
- Claude가 일을 끝내면 잠깐 알려 줍니다.
- 14가지 동작을 하는 여우. 말풍선과 창은 시스템 언어(한국어·영어), 메뉴는 영문입니다.

## 안전

- **자동 허용은 없습니다.** 직접 누른 답만 전달합니다.
- 앱이 꺼져 있거나, 연결이 안 되거나, 약 2분 안에 답이 없으면 원래 터미널 질문이 뜹니다.
- 통신은 내 컴퓨터 안(`127.0.0.1`, 47821번)에서만 합니다. 앱과 훅은 켤 때마다 새로 만드는, 나만 읽을 수 있는 번호표로 서로를 확인합니다(번호표 자체는 보내지 않음).
- **한계:** 같은 사용자 권한으로 이미 실행 중인 악성 프로그램은 막지 못합니다.

## 필요한 것

macOS 13 이상, Claude Code, `/usr/bin/python3`, Xcode 명령줄 도구(`xcode-select --install`)

## 설치

1. `git clone https://github.com/minjinlee-dev/nodi.git && cd nodi && ./build.sh` → `build/Nodi.app` 더블클릭(응용 프로그램 폴더로 옮겨도 됩니다).
2. 메뉴 막대 아이콘(또는 여우 우클릭) → **Manage Connections…**
3. **폴더 추가**로 작업 폴더를 고르거나, **모든 Claude Code 세션에 켜기**를 체크합니다.
4. Claude Code를 새로 열면 허용 질문이 말풍선으로 뜹니다.

Nodi는 설정 파일에 자기 훅 항목만 넣고 빼며, 고치기 전 원본을 `.nodi-backup`으로 남깁니다.

## 끄기·지우기

1. 연결 관리 창에서 폴더마다 **연결 끊기**, 전체 켜기 체크 해제
2. **Start at Login**을 켰다면 끄고 **Quit Nodi**
3. `Nodi.app`과 `~/Library/Application Support/Nodi/` 삭제(원하면 `.nodi-backup` 파일도)

## 한계

Claude Code만 됩니다(claude.ai 채팅 앱은 안 됨). macOS만 지원합니다. 공증을 받지 않았으므로 직접 빌드해서 쓰세요.

## 라이선스

[MIT](LICENSE). 그림 출처는 [CREDITS.md](CREDITS.md).

Nodi는 Anthropic과 관련 없는 개인 프로젝트입니다.
