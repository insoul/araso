# 고정 모드

자동 모드는 단어마다 영어·한국어·일본어를 판단한다. 고정 모드는 판단하지 않고 한 언어로만 친다.
이 문서는 지금 코드가 고정 모드에서 하는 일과, 그렇게 정한 까닭을 적는다. 사용자용 설명은 README의 "고정
모드"에 있다.

## 모드

- `Mode`는 `auto`, `korean`, `english` 셋이다. 입력기 전체에 값이 하나다(`Runtime.mode`).
- Araso가 켜지면 자동 모드로 시작한다. 마지막에 쓴 고정 모드는 user defaults의 `lastFixedMode`에 남는다
  (`FixedModeDefaults`). 자동 모드에서 고정 모드 키를 누르면 그 모드로 간다.
- `InputController`는 입력창마다 자동 세션(`InputSession`) 옆에 고정 모드용 `FixedModeCoordinator`를 하나
  둔다. 키는 `Runtime.mode`에 따라 둘 중 하나로 간다.
- 모드가 바뀌면 이전 세션을 정리한다(`settleOnModeChange`). 조합 중인 음절을 넣고, 읽기 목록을 닫고, 자동
  세션은 새 입력창처럼 맥락(run, 앞 단어의 언어, 뒤집기 창)을 잊는다.
- IMK 입력 모드(`ComponentInputModeDict`)는 쓰지 않는다(2026-10-28 실험). 모드는 TIS에 등록되고 프로그램으로
  선택되며 `setValue(_:forTag:)`로 모드 ID가 온다. 하지만 시스템 설정(추가 창, 선택 패널)과 ⌃Space 전환
  팝업은 모드를 보여 주지 않고, 입력 메뉴는 모드가 둘 이상 켜지면 Araso를 통째로 뺀다. 한국어 입력기의 키
  구성을 그대로 따라도 같다. `TISEnableInputSource`도 모드에 효과가 없다(noErr). macOS 27의 이 UI들은 appex
  입력기의 모드만 받는 것으로 보인다.

## 켜고 끄기 (`Settings.fixedModes`)

- 기본은 꺼짐이다. 설정 창의 **고정 모드** 탭(`SettingsTab.fixed`, `FixedModesPane`)에서 켠다. 그 탭에 고정 모드 키,
  한/영 전환 키, 메뉴 막대 표시도 있다.
- 꺼져 있으면:
  - 모드는 언제나 자동이다. 켜져 있다가 끄면 설정을 다시 읽을 때 자동으로 돌아간다(`Runtime.apply`).
    `Runtime.setMode`는 자동만 받는다.
  - 고정 모드 키는 앱으로 간다. 한/영 전환 키는 고정 모드에서만 동작하므로 아무것도 하지 않는다. 일시정지 키는
    일시정지만 한다.
  - 메뉴 막대 아이템이 사라진다(`ModeStatusItem`의 `shown`). 입력 메뉴의 모드 항목도 없다.
  - 앱별 모드는 적용하지 않고, 설정 창 **앱별**에 모드 칸을 보이지 않는다.
  - 일시정지 키를 고를 때 고정 모드의 두 키와 겹쳐도 된다.

## 앱별 모드 (`AppPolicy.mode`)

- `apps.json`의 `mode`: `"auto"`는 자동, `"fixed"`는 마지막에 쓴 고정 모드다. 없으면 지금 모드를 유지한다.
  기본값(`"*"`), 터미널 그룹, 앱마다 정할 수 있다.
- 다른 앱의 입력창이 활성화되면 그 앱의 모드로 바꾼다(`InputController.enterApp`, `activateServer`에서).
  직전에 활성화된 앱을 `Runtime.frontApp`에 둔다. 같은 앱의 다른 입력창으로 가면 바꾸지 않으므로, 앱 안에서
  바꾼 모드는 그대로 간다.
- 바꿀 때는 키로 바꿀 때와 같이 이전 세션을 정리하고 캐럿 아래에 모드를 보인다(`switchMode`).

## 터미널 그룹 (`AppPolicies.terminalsKey`)

- `apps.json`의 `"@terminals"`는 앱 여러 개가 같이 쓰는 설정이다. `apps`에 번들 ID를 적는다.
  ```json
  "@terminals": { "apps": ["com.cmuxterm.app", "com.stablyai.orca"],
                  "conversionThreshold": 0.97, "holdSpace": true, "mode": "fixed" }
  ```
- 그룹의 앱은 기본값 위에 그룹 설정을, 그 위에 자기 항목을 쓴다(`AppPolicies.base(for:)`, `policy(for:)`).
- 설정 창 **앱별**의 "터미널" 카드가 예외 앱 카드 위에 있다. 그룹에 앱을 넣으면 그 앱의 항목은 지운다
  (`addTerminal`). 빼면 기본값을 따른다.
- `@`로 시작하는 키는 앱이 아니다. 번들 ID는 `@`로 시작하지 않는다. `AppPolicies.apps`에 들지 않는다.
- 그룹의 앱은 고정 모드에서 언제나 터미널로 다룬다(아래 "터미널"의 판정). 그룹에 없는 앱은 앱이 글자를
  돌려주는지로 판정한다.

## 키

| 키 | 설정 | 기본 | 하는 일 |
|---|---|---|---|
| 고정 모드 키 | `fixedModeKey` | ⌘⇧Space | 자동 ↔ 마지막 고정 모드 |
| 한/영 전환 키 | `languageKey`, 없으면 `pauseKey` | 오른쪽 ⌘ 탭 | 한글 ↔ 영문 고정 (단어는 그대로) |
| 일시정지 키 | `pauseKey` | 오른쪽 ⌘ 탭 | 이 입력창에서 키를 친 그대로 넘김 |
| 언어 바꾸기 키 | 앱별 `switchKeys` | 오른쪽 ⌥ 탭, ⇧Esc | 앞 단어를 한글 ↔ 영문으로, 읽기 목록과 함께 |

- 각 키는 수식 키 단독 탭(flagsChanged에서 읽음) 또는 단축키(keyDown에서 읽음)다. 탭은 뗄 때 동작한다.
- `languageKey`가 없으면 고정 모드에서는 일시정지 키가 한/영 전환을 한다(`pauseKeySwitchesLanguage`).
  `languageKey`를 정하면 일시정지 키는 고정 모드에서도 일시정지한다.
- 설정 창에서 세 키(일시정지, 고정 모드, 한/영 전환)는 서로 같은 키를 고를 수 없다.
- 오른쪽 ⌘를 누르는 순간 전환하는 방식은 쓸 수 없다. 앱이 ⌘ 단축키(⌘F)를 입력기보다 먼저 가져가고, Orca는
  수식 키 이벤트를 두 번 보내기도 한다. 그래서 사용자는 Karabiner로 오른쪽 ⌘를 F18로 바꾸고 일시정지 키를
  F18로 정해서 쓴다(2026-10-29).
- ⌘Space는 Spotlight가 갖고 있어서 기본값이 아니다. Caps Lock은 macOS 27에서 입력기에 오지 않는다.

## 입력 (`FixedSession`)

- **한글 고정**: 조합 중인 음절 하나에만 밑줄이 있다. macOS 2벌식처럼 겹받침의 둘째 자음은 다음 음절로 간다
  (갑 + ㅏ → 가바). `HangulComposer`를 쓰므로 한글 자판 설정(2벌식, 3벌식)을 따른다.
- **영문 고정**: 모든 키를 앱에 넘긴다.
- 자모가 아닌 키(Space, 문장부호, 숫자, Return, 화살표, Tab)는 음절을 넣고 앱으로 간다.
- 세션은 마지막 경계 뒤로 친 글자를 `run`에 기억한다. Delete는 그 끝을 지우고, 경계 키는 비운다.
- Space를 치면 그 앞 단어를 다음 키까지 `wordBeforeSpace`에 둔다.

## 한/영 전환 키 (`FixedModeCoordinator.toggle`)

- 조합 중인 음절을 넣고 다른 고정 모드로 바꾼다. 단어는 바꾸지 않는다. 앞 단어는 ⌥가 바꾼다.
- 터미널에서는 세션이 아는 캐럿 앞 단어를 다음 모드의 세션에 넘긴다(아래 "모드 너머로 단어를 넘긴다").
- ⌘가 단어도 바꾸던 방식(엔진 판단으로 되돌리고, 연달아 누르면 단어와 모드를 하나씩 바꾸는 순환)은 헷갈려서
  버렸다. ⌘는 모드, ⌥는 단어만 맡는다(2026-10-31).

### 키로 받은 전환은 다음 차례에 (`InputController.fixedToggle`)

- keyDown으로 받은 전환 키(F18)는 그 키 동안 아무것도 쓰지 않는다. 조합 중인 음절은 다음 런 루프 차례에
  키 이벤트 밖으로 넣는다. 그동안 그 키는 보이지 않는 조합 글자로 앱에서 감춘다(`hideFromPage`).
- Chromium은 한 키 동안 넣은 글자 뒤에 같은 키에서 조합 글자가 오면 앞의 글자를 버린다(Claude 데스크톱 앱).
- Ghostty 기반 터미널(cmux)은 키 동안 입력기가 넣은 글자를 그 키의 글자로 보낸다. F18처럼 글자가 아닌 키는
  넣은 글자를 버리고 escape 시퀀스(`ESC [32~`)를 보내서, 셸에 `~`만 남았다(`호` + F18).

## 읽기 목록 (`FixedWordSwitch`)

- 언어 바꾸기 키(오른쪽 ⌥)는 엔진의 판단과 상관없이 캐럿 앞 단어를 다른 글자(한글 ↔ 영문)로 바로 바꾸고,
  모드는 그대로 둔다. 읽기 목록도 띄운다. 자동 모드와 같은 `WordReadings`를 쓰고, 순서는 처음 단어, 다른 글자,
  나머지(영문 + 조사, `cm에`)다(`otherFirst`).
- 캐럿 바로 앞에 단어가 없으면 Space 하나 앞 단어를 바꾼다. Space는 그대로 두고 단어와 함께 바꾼다
  (`trailing`). `호 `에서 ⌘로 영문으로 바꾼 뒤 ⌥로 `gh `.
- 한 번 더 누르면 다음 읽기, 목록을 클릭하거나 숫자를 누르면 그 읽기다.
- 다음 키가 오면 목록이 닫히고, 남은 읽기가 처음 읽기와 다르면 사전에 기록한다(`DictionaryEngine.learn`:
  한 번이면 기울이고, 두 번이면 기억한다). URL·경로 안에서는 기록하지 않는다.
- 키 두 개 이하로 친 단어(`gh` → `호`, `ci` → `챠`)는 기록하지 않는다(`FixedWordSwitch.learnedKeys`). 고정
  모드에서 바꾼 짧은 단어는 자동 모드의 판단에 노이즈만 된다.
- 목록 뒤에 지금 모드(`한`, `A`)를 따로 떨어진 캡슐로 보인다(`StripHUD.modeTag`). 전환 때 캐럿 아래 표시와
  모양과 색이 같다(한글은 주황 #ff9500, Hammerspoon IMEHint와 같은 색, 영문은 초록 #30b050). 선택 칸이 아니다. 목록은
  앞 단어의 읽기이고, 모드는 다음에 칠 글자의 것이라 뒤에 둔다.
- 선택 칸 색은 그 읽기의 언어를 따른다(`CaretPanel.fill(for: Language)`). 한글은 같은 주황, 영문은 같은 초록, 영문 + 한글은
  파랑과 주황의 중간(Display P3에서 평균), 그 밖은 파랑이다. 자동 모드의 읽기 목록과 기록 표시도 같다.
- 목록 자리는 ⌥가 글자를 쓰기 전에 캐럿에서 읽고, 목록이 열린 동안과 기록 표시까지 그 자리를 쓴다
  (`InputController.fixedStripPlace`). 쓴 직후에 읽으면 Orca가 가끔 창 왼쪽 위를 돌려줬다.
- 목록이 열린 채 전환 키를 누르면 모드만 바꾼다. 목록은 열린 채로 다음 모드로 넘어가고(`handOverList`,
  `takeOverList`), 뒤의 모드 캡슐만 바뀐다. 캐럿 아래 모드 표시는 띄우지 않는다. ⌥는 같은 목록에서 이어 가고,
  다른 키가 오면 그때 기록한다.

### 바꿀 단어

⌥는 캐럿 앞 단어를 찾는다. 다음 순서로 처음 찾은 것을 쓴다.

1. 터미널에서 지금 치던 단어(`run` + 조합 중인 음절).
2. 터미널에서 Space 하나로 끝난 단어(`wordBeforeSpace`).
3. 앱의 글자: 캐럿 앞 단어(`CaretWord.word(before:)`).
4. 앱의 글자: Space 하나 바로 앞 단어(`word(beforeSpace:)`).

- 단어는 한 문자 체계로만 된 것이다. 라틴 글자만, 또는 2벌식 역변환(`DubeolsikLayout.keys(for:)`)이 아는
  한글만 단어가 된다. 숫자, 문장부호, 공백은 경계다.
- 두 문자 체계가 붙어 있으면 끝의 것만 단어다(`CaretWord.lastScript`). ⌥로 `ㅁㅇㅇ`을 `add`로 바꾼 뒤 바로
  `ㅁㅇㅇ`을 다시 치면 `addㅁㅇㅇ`이 되고, 다음 ⌥는 뒤의 `ㅁㅇㅇ`만 바꾼다. 터미널도 같다: 세션의 `run`에서
  끝의 것만 지우고 다시 쓰고, 앞의 `add`는 `run`에 그대로 둔다(`FixedWordSwitch.typedWord`).
- 3벌식에는 역변환이 없어서 단어를 찾지 않는다.
- 한글 모드에서 목록이 열린 채(⌥ 직후, 또는 ⌘로 넘겨받은 직후) 자모를 치면 읽기의 끝 음절과 조합한다. 그 음절을
  여기서 쳤다면 아직 조합 중이었을 것이기 때문이다(`관ㄹ` + `ㅣ` → `관리`, `관` + `ㅣ` → `과니`, `관` + `ㄱ`은
  그대로 `관ㄱ`). `otherKey`가 끝 음절을 세션에 넘기고(`FixedSession.resume(syllable:)`), 다음 키 하나에만
  쓴다(`takeBack`). 앱의 글자에서는 캐럿 바로 앞에 그 음절이 있을 때만 끝이 캐럿인 범위로 바꾼다(macOS
  텍스트 뷰는 다른 범위의 insert를 캐럿에 넣는다). 빈 insert는 macOS 텍스트 뷰에 닿지 않으므로 앞 글자를
  함께 다시 넣는다. 그래서 입력창 맨 앞의 한 글자는 조합하지 않는다. 터미널에서는 DEL 하나로 지운다.
  2벌식 역변환으로 같은 음절이 나올 때만 한다(3벌식 제외).
- 선택 범위가 있거나 단어가 없으면 목록이 뜨지 않는다.
- 터미널로 판정한 입력창에서는 3, 4를 쓰지 않는다(아래 "앱의 글자를 읽지 않는다").

### TextEdit: 음절을 먼저 넣고 다음 차례에 바꾼다 (`commitBeforeToggle`)

- TextEdit은 한 키 안에서 넣은 글자를 같은 키 안에서 다시 읽으면 아직 반영하지 않은 값을 준다.
- 조합 글자가 있으면 TextEdit은 준 범위와 상관없이 조합 글자만 바꾼다(`/ㄷ턋` → `/ㄷexit`).
- 그래서 조합 중일 때 ⌥를 누르면 음절을 먼저 넣고, 단어는 다음 런 루프 차례에 바꾼다. 터미널에서는 읽기가
  조합 글자 자리에 들어간다(`pending`).

## 터미널

터미널(Orca, cmux)은 입력기에 셸의 글자를 돌려주지 않는다. 그래서 캐럿 앞 단어를 앱에서 읽을 수 없고,
범위를 바꿀 수도 없다.

### 판정

- 세션은 키마다 앱의 캐럿 앞 글자를 `run`과 견준다(`FixedSession.observe`). **영문을 칠 때만** 본다.
  - 영문 두 글자 이상이 그대로 보이면 앱이 글자를 가진 것이다(`echoed`). Orca는 첫 글자 하나는 돌려준다.
  - 다르면 `missed`다.
  - 한글은 어느 쪽의 증거도 아니다. 세션이 넣은 한글은 Orca의 숨은 입력 칸에 남는다. Chromium은 일반
    입력창에서도 조합 중인 음절을 캐럿과 다른 자리라고 알려 준다(Claude 데스크톱 앱이 그래서 터미널로
    잘못 판정됐다, 2026-10-30).
- `held`: 이번 run이 보여 준 것. `heldBefore`: 이 입력창과 이 앱이 전에 보여 준 것.
  - 입력창마다 `InputController.fixedHeld`에, 앱마다 user defaults `fixedHeldByApp`에 남는다. 그래서
    한 글자만 치거나 한글만 칠 때도 판정을 쓴다.
- `appHoldsNoText`(`isTerminal || (held ?? heldBefore) == false`)이면 터미널로 다룬다. `runIsOnlyHere`는 그중
  단어가 있을 때다.
- 앱별 설정의 터미널 그룹에 넣은 앱은 보여 준 것과 상관없이 터미널이다(`FixedSession.isTerminal`,
  `Runtime.makeCoordinator`). 이런 앱에서는 `observe`를 하지 않는다. Orca의 숨은 입력 칸은 가끔 친 두 글자를
  그대로 돌려줬다. 그 한 번으로 글자를 돌려주는 앱으로 굳었고, ⌥가 그 칸에 남은 글자(셸이 지운 글자)를 바꾸거나
  단어를 못 찾았다(2026-10-31).
- 처음 쓰는 터미널에서 영문을 한 번도 치지 않았으면 아직 모른다. 그때는 일반 입력창처럼 처리한다.

### 지우고 다시 쓴다 (`CaretWord.retype`)

- 바꿀 때는 단어의 글자 수만큼 DEL(U+007F)을 보내고 새 단어를 넣는다. 셸의 줄 편집기(zsh ZLE)는 DEL을
  Backspace로 받는다. 한글 음절 하나도 DEL 하나다.
- 조합 중인 음절은 아직 터미널에 가지 않았으므로 DEL을 보내지 않는다(`pending`).
- 키 이벤트 밖(수식 키 탭, 메뉴, 클릭)에서는 DEL과 새 단어를 조합 글자로 넣고 바로 확정한다. Chromium은 키
  이벤트 밖에서는 확정된 조합만 페이지에 넘긴다.
- 키 이벤트 안(⌥Space, ⇧Esc)에서는 DEL과 새 단어를 한 번에 넣는다. 언제나 두 글자 이상이다. Chromium은 DEL
  하나만 넣으면 키로 보내고, 같은 키에서 넣은 조합 글자가 그것을 앞질렀다(Orca, 2026-10-30).

### 앱의 글자를 읽지 않는다

- 터미널로 판정한 입력창에서는 앱의 캐럿 앞 글자를 단어로 쓰지 않는다. Orca의 숨은 입력 칸은 셸이 지운 뒤에도
  마지막 글자를 갖고 있다. `rhwjd`를 치고 다 지운 뒤 바꾸면 남은 `d`가 `ㅇ`이 됐다.

### 모드 너머로 단어를 넘긴다 (`FixedModeCoordinator.left`)

- 전환 키는 세션이 아는 캐럿 앞 단어(치던 단어, 또는 Space로 끝난 단어)를 다음 모드의 세션에 넘긴다
  (`takeOver(left:)`, `resume(after:)`, `resume(beforeSpace:)`). 그래서 ⌘ 다음 ⌥가 그 단어를 찾는다.
- 읽기 목록에서 고른 읽기는 `run`이나 `wordBeforeSpace`에도 반영한다(`followReading`).

### 한계

- 클릭이나 키 없이 옮긴 캐럿은 보이지 않는다.
- Orca의 편집기와 터미널은 같은 앱이라 앱별 판정을 함께 쓴다.

## Chromium 앱의 단축키 (`hideFromPage`)

- Chromium 앱은 입력기가 조합 없이 받은 키도 페이지에 넘긴다. Orca에서 ⌘⇧Space가 모드를 바꾸면서 Space도
  입력됐다.
- 그래서 keyDown에서 받은 단축키(고정 모드 키, 일시정지 키, 한/영 전환 키)는 보이지 않는 조합 글자(U+200B)를
  잠깐 넣었다가 다음 차례에 지운다. 키를 누르고 있어 반복될 때도 같다.
- 수식 키 탭은 이것이 필요 없지만 뗄 때 동작한다.

## 다른 경우

- **일시정지**: 고정 모드에서도 일시정지할 수 있다(`languageKey`를 정했을 때). 일시정지하면 조합 중인 음절을
  먼저 넣는다. 모드를 바꾸면 일시정지가 풀린다.
- **vim**: vim이 노멀 모드라고 알리면 키는 그대로 vim에 간다. 전환 키는 모드를 바꾸고, ⌥는 아무것도 하지
  않는다.
- **암호 입력**: 터미널이 암호를 묻는 동안(`PasswordPrompt`) 키는 그대로 간다. 전환 키는 모드를 바꾸고, ⌥는
  아무것도 하지 않는다. DEL이 암호 칸에 들어가면 안 된다. 암호 입력이 시작되면 조합 중인 음절을 넣고 `run`을
  잊는다.
- **포커스가 바뀔 때**: 음절을 넣고 `run`을 잊고 읽기 목록을 닫는다(`commitFixed`).

## 표시

- 입력창에 들어갈 때도 고정 모드를 켰으면 캐럿 아래에 지금 모드를 잠깐 보인다(`showModeOnEntering`). 입력창에 들어가면
  일시정지가 풀리므로 일시정지 상태로 보이는 일은 없다. 캐럿 위치를 모르거나, 마스킹 입력창이나 비밀번호 입력 중이면 띄우지 않는다.
- 일시정지를 풀 때도 지금 모드를 보인다(`InputController.togglePause`). 일시정지 때의 빗금 친 `A/한`과 맞춘 것이다.
- 모드가 바뀌면 캐럿 아래에 잠깐 모드를 보인다(`PauseHUD.show(mode:)`). 한글 고정은 주황(`CaretPanel.koreanFill`),
  영문 고정은 초록(`englishFill`), 자동은 시스템 표시와 같은 파랑이다. 영문까지 파랑이면 자동 모드와 한눈에 구분되지 않는다. 읽기 목록이 열려 있으면 목록 뒤의 모드 캡슐이 대신한다.
- 메뉴 막대에 Araso의 아이템을 따로 띄운다(`ModeStatusItem`, 설정 `menuBarIndicator`). 입력 소스 아이콘은
  번들이 서명돼 있어서 바꿀 수 없다.
- 그 아이템의 글자에 한/영 색을 입힌다(설정 `menuBarLanguageColors`, 기본 켜짐). 배경이 아니라 글자 색이다.
  고정 모드에서 한글은 주황, 영문은 초록이다. 캐럿 아래의 색과는 다르다. 메뉴 막대가 중간 파랑(#6080A0, 바탕화면이
  비침)이면 진한 색이 잘 안 보여서, 메뉴 막대가 어두우면 파스텔톤(#FFC98A, #A8F0B8), 밝으면 진한
  색(#C25700, #1B8A3A)을 쓴다.
  자동 모드는 색을 바꾸지 않고, 자동 모드에서 일시정지하면 지금 치는 언어의 글자와 빗금만 색을 입힌다. 흐린 글자는
  메뉴 막대 색 그대로다. 색이 있으면 템플릿
  이미지가 아니어서 메뉴 막대가 칠해 주지 않으므로, 템플릿의 모양을 그릴 때마다 채운다(`ModeStatusItem.layered`).
- 아이콘(`scripts/make-icon.swift`): 자동 `A/한`(빗금은 빈 틈), 한글 고정 `한`, 영문 고정 `A`. 어느 모드든
  일시정지하면 빗금을 그은 `A/한`이다.
- 입력 메뉴에 "한글/영문 바꾸기(키)"와, `languageKey`를 정했으면 일시정지 항목이 있다.

## 로그

- 친 글자는 남기지 않는다.
- `handle fixed <키 종류> handled=… run=<길이> echoed missed before app=…`
- `toggle <판정 근거> app=…`
- `switch fixed readings=<개수> selected=… <판정 근거> at=<목록 자리> app=…`
- debug 줄을 보려면 `/usr/bin/log stream --predicate 'subsystem == "com.nyttastudio.inputmethod.Araso"' --level debug`.

## 코드와 테스트

| 파일 | 내용 |
|---|---|
| `Sources/ArasoCore/FixedSession.swift` | 음절 조합, `run`, 터미널 판정 |
| `Sources/ArasoCore/FixedModeCoordinator.swift` | 전환 키, ⌥와 읽기 목록, `left` |
| `Sources/ArasoCore/CaretWord.swift` | 단어 찾기, `retype` |
| `Sources/ArasoCore/WordReadings.swift` | `FixedWordSwitch` |
| `Sources/ArasoCore/Settings.swift` | `fixedModes`, `fixedModeKey`, `languageKey` |
| `Sources/ArasoCore/AppPolicy.swift` | 앱별 `mode`, 터미널 그룹 |
| `Sources/Araso/SettingsWindow.swift` | 고정 모드 탭, 앱별의 터미널 카드와 모드 칸 |
| `Sources/Araso/InputController.swift` | 키 경로, 탭, `hideFromPage`, 미룬 전환, 앱별 판정 기억, 목록 자리 |
| `Sources/Araso/CaretPanel.swift`, `PauseHUD.swift` | 읽기 목록과 모드 캡슐, 캐럿 아래 모드 표시와 색 |
| `Tests/ArasoCoreTests/FixedModeCoordinatorTests.swift` | 위 동작 대부분 |
| `Tests/ArasoCoreTests/CaretWordTests.swift`, `WordReadingsTests.swift`, `FixedSessionTests.swift` | 단어 찾기, 목록과 기록, 음절 조합 |
