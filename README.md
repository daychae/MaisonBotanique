# Maison Botanique: Noël Under Glass

![Maison Botanique](Exhibition/thumbnail.png)

Apple Vision Pro용 몰입형 공간 앱이에요. 눈이 내리는 크리스마스 밤, 불이 켜진 유리 온실 안에 들어가 조명과 눈을 바꾸고, 손으로 오너먼트와 선물을 집어 트리를 꾸밀 수 있어요.

> An immersive visionOS experience: step into a glass conservatory on a snowy Christmas night, adjust the lights and snowfall, and decorate the tree by picking up ornaments and gifts with your hands.

- **플랫폼**: Apple Vision Pro (visionOS 27)
- **기술**: SwiftUI · RealityKit · ARKit, Blender, Python
- **코드**: Swift 약 6,800줄

## 주요 기능

| 기능 | 설명 |
|---|---|
| 몰입형 유리 온실 | 철골 유리 돔, 분수, 화단, 크리스마스트리가 있는 온실을 실제 크기로 걸어 다니며 볼 수 있어요 |
| 손으로 꾸미기 | 오너먼트와 선물을 두 손가락으로 집어 옮겨요. 트리 가까이 놓은 오너먼트는 가지에 걸리고, 선물은 트리 아래 바닥에 자리 잡아요 |
| 조명 조절 | 전구 줄 · 트리 전구 · 촛불 · 길 조명 · 가로등 · 달빛을 묶음별로 조절해요. 전구는 백열등처럼 은은하게 깜빡여요 |
| 눈 | 온실 바깥에만 내려요. 천천히 내리는 눈부터 휘몰아치는 눈까지 결을 바꿀 수 있어요 |
| 실제 달 모양 | 오늘 날짜로 달의 위상을 계산해 초승달·반달·보름달을 그려요. 달빛 세기도 달이 찬 만큼 바뀌어요 |
| 크리스마스 D-day | `time.apple.com`에서 받은 시각으로 크리스마스까지 남은 날을 보여 줘요. 연결이 안 되면 기기 시계를 써요 |
| 따라오는 HUD | 오른손으로 누르기 편하도록 사용자의 오른쪽 앞에 떠 있어요. 걸어가거나 몸을 돌리면 부드럽게 따라와요 |
| 공간 음향 | 분수 물소리는 분수 쪽에서 들려요. 오르골 캐럴은 끊김 없이 반복돼요 |

## 구현하면서 풀어 본 문제

### Blender에서 Tripo로: 애셋 퀄리티 높이기
처음에는 온실, 화단, 꽃, 장식을 모두 Blender에서 직접 만들어 장면을 구성했어요. 공간 구조는 잡혔지만, Vision Pro로 가까이 들여다보면 식물과 장식의 디테일이 부족했어요. 그래서 퀄리티를 높이려고 AI 3D 생성 도구인 Tripo로 고품질 모델을 만들어 쓰기로 했어요.

다만 장면을 처음부터 다시 만들지 않고, Blender로 만든 장면을 뼈대로 남겨 두었어요.
- Tripo 모델은 Blender에서 다듬고 크기와 방향을 맞춘 뒤 USDZ로 변환했어요.
- 앱이 실행될 때 원래 모델의 자리와 크기를 읽어, 그 자리에 Tripo 모델을 바꿔 끼우도록 만들었어요 (`AssetSwap.swift`). 어떤 모델을 무엇으로 바꿀지는 `AssetSwap.json`에 적어 두어서, 코드를 고치지 않고 모델을 하나씩 바꿔 볼 수 있어요.
- 덕분에 배치는 Blender에서 잡은 그대로 두고, 모델 퀄리티만 단계적으로 올릴 수 있었어요.

모델을 바꾸면서 메모리가 커지는 문제가 생겼어요. 이 문제는 아래에서 해결했어요.

### 메모리 줄이기 (앱이 꺼지는 문제)
장식을 고를 때 앱이 꺼지는 문제가 있어서 메모리를 단계적으로 줄였어요.
- 온실 모델에서 Tripo 모델로 대체되어 보이지 않게 된 원래 오브젝트 156개(약 90만 면)를 USD 단계에서 지웠어요 (25MB → 1.6MB) — `Tools/strip_usda.py`
- 크리스마스 장식 세트에서도 쓰지 않는 오브젝트 47개를 지웠어요
- 원본 꽃 모델을 불러오지 않고, 미리 잰 크기로 대체 모델만 맞춰 쓰도록 바꿨어요
- 바닥 · 하늘 텍스처 해상도를 줄이고, 소리 파일은 메모리에 다 올리지 않고 스트리밍해요
- 앱에 쓰이지 않던 파일을 빌드에서 뺐어요

결과적으로 시뮬레이터 측정값(RSS)은 약 448MB에서 300MB로, 앱 크기는 168MB에서 64MB로 줄었어요. 지금 앱이 실제로 쓰는 메모리(`footprint` 기준)는 약 140MB예요.

### 끊김 없이 반복되는 캐럴
`Tools/make_carols.py`는 오르골 소리로 옛 캐럴 4곡(Silent Night, Jingle Bells, Deck the Halls, We Wish You a Merry Christmas)을 직접 합성해요. 반복할 때 이음매가 없도록, 마지막 곡의 잔향을 잘라 내지 않고 파일 맨 앞으로 감아 넣었어요. 그래서 끝과 처음이 자연스럽게 이어져요 (2분 49초).

### 반투명한 유리 뒤의 달
달을 반투명 판으로 그렸더니 그리는 순서 때문에 유리 돔 뒤에서 사라졌어요. 그래서 달 모양대로 오려 낸 불투명 재질(alpha cutout)로 바꿔 해결했어요.

### 사실적인 표현
판타지 효과 없이 실제로 있을 법한 광원만 쓰는 걸 원칙으로 했어요. 백열 전구, 촛불, 달빛, 가로등만 써요.

## 코드 구성

| 파일 | 역할 |
|---|---|
| `MaisonBotanique/StudioLily.swift` | 온실 장면 구성: 모델 불러오기, 하늘, 햇빛 · 반사 환경, 분수 |
| `MaisonBotanique/AssetSwap.swift` | 원래 모델을 고품질 모델로 바꿔 끼우기, 바닥 재질 (`AssetSwap.json`으로 설정) |
| `MaisonBotanique/Christmas.swift` | 크리스마스 장면, 조명 컨트롤, 눈, 장식 배치, HUD, 시각 동기화, 소리 |
| `MaisonBotanique/Moon.swift` | 달의 위상 계산과 달 그리기 |
| `MaisonBotanique/Items.swift` | 집을 수 있는 장식 목록 |
| `MaisonBotanique/ImmersiveView.swift` | 몰입 공간 진입점 |
| `Tools/make_carols.py` | 캐럴 합성 스크립트 |
| `Tools/strip_usda.py` | 보이지 않는 오브젝트를 USD에서 지워 모델을 가볍게 만드는 스크립트 |

## 직접 빌드하려면

이 저장소에는 **코드만** 들어 있어요. 3D 모델(`.usdz`), 환경맵(`.exr`), 소리(`.wav`, `.m4a`)는 라이선스와 용량 때문에 포함하지 않았어요. 그래서 그대로 빌드하면 장면이 비어 보여요.

- 필요한 모델 파일 이름은 `MaisonBotanique/AssetSwap.json`과 각 Swift 파일에서 불러오는 이름을 보면 알 수 있어요.
- 캐럴은 `python3 Tools/make_carols.py`로 다시 만들 수 있어요 (numpy 필요).
- 3D 모델은 Tripo AI 유료 요금제로 생성한 뒤 Blender에서 다듬었어요.

Xcode에서 `Maison Botanique.xcodeproj`를 열고 `MaisonBotanique` 스킴을 visionOS 기기나 시뮬레이터로 실행하면 돼요.

## 라이선스

코드는 포트폴리오 열람용으로 공개해요. 3D 모델, 텍스처, 소리 등 애셋은 포함하지 않았고 재배포할 수 없어요.
