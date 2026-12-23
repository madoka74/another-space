# 사실감 점검 결과 (tools/check/realism.py 가 만듦 — 손으로 고치지 않음)

## 성능 예산 (그림 메모리)

그림 695장, 기기에서 펼치면 모두 2208.8MB (art 226.7MB, sky 497.7MB, tex 1484.4MB)
  tex·sky 1982.1MB: 기준 2284.1MB 안 (한도 2398.3MB)
  큰 그림: tex/mid_ridge.png 4096×1024, tex/mid_ridge_a.png 4096×1024, tex/mid_ridge_ln.png 4096×1024, tex/mid_ridge_lna.png 4096×1024, sky/sky_afternoon_clear.jpg 4096×1024, sky/sky_afternoon_cloudy.jpg 4096×1024

## 하늘의 해 방향 (앱 그늘 방향 135°와 같아야 함)

✓ 맞음 · ✗ 20° 넘게 다름 · 점(·) 해가 또렷하지 않아 재기만 함

  ✓ afternoon_clear        해 방위  135° 고도  26° 또렷함 0.98 (앱 그늘 방향과 0° 차이)
  ✓ afternoon_cloudy       해 방위  135° 고도  46° 또렷함 0.94 (앱 그늘 방향과 0° 차이)
  ✓ afternoon_overcast     해 방위  135° 고도  24° 또렷함 0.96 (앱 그늘 방향과 0° 차이)
  ✓ afternoon_storm        해 방위  135° 고도  45° 또렷함 0.70 (앱 그늘 방향과 0° 차이)
  ✓ dawn_clear             해 방위  135° 고도  12° 또렷함 0.96 (앱 그늘 방향과 0° 차이)
  ✓ dawn_cloudy            해 방위  135° 고도  46° 또렷함 0.95 (앱 그늘 방향과 0° 차이)
  ✓ dawn_overcast          해 방위  135° 고도  26° 또렷함 0.99 (앱 그늘 방향과 0° 차이)
  ✓ dawn_storm             해 방위  135° 고도  26° 또렷함 0.99 (앱 그늘 방향과 0° 차이)
  ✓ dusk_clear             해 방위  135° 고도  10° 또렷함 0.94 (앱 그늘 방향과 0° 차이)
  ✓ dusk_cloudy            해 방위  135° 고도   8° 또렷함 0.94 (앱 그늘 방향과 0° 차이)
  ✓ dusk_overcast          해 방위  135° 고도  16° 또렷함 0.95 (앱 그늘 방향과 0° 차이)
  ✓ dusk_storm             해 방위  135° 고도  16° 또렷함 0.95 (앱 그늘 방향과 0° 차이)
  ✓ morning_clear          해 방위  135° 고도  11° 또렷함 0.96 (앱 그늘 방향과 0° 차이)
  ✓ morning_cloudy         해 방위  135° 고도  34° 또렷함 0.97 (앱 그늘 방향과 0° 차이)
  ✓ morning_overcast       해 방위  135° 고도  24° 또렷함 0.96 (앱 그늘 방향과 0° 차이)
  ✓ morning_storm          해 방위  135° 고도  24° 또렷함 0.96 (앱 그늘 방향과 0° 차이)
  · night_clear            해 방위  135° 고도   6° 또렷함 0.94
  · night_cloudy           해 방위  132° 고도   6° 또렷함 0.91
  · night_overcast         해 방위  136° 고도  24° 또렷함 0.95
  · night_storm            해 방위  137° 고도  46° 또렷함 0.68

## 지평선 띠 (해상도·위 끝 — 빌드를 막음)

가까운 띠 1°에 24px, 가운데 12px, 먼 띠 8px 이상, 맨 위 줄은 비어야 함 (하늘에 잘린 줄이 없게)

  ✓ camp     pano_hills       층 0, 거리 270m, 1°에 가로 23·세로 23px (최소 8)
  ✓ camp     mid_ridge        층 1, 거리 140m, 1°에 가로 80·세로 79px (최소 12)
  ✓ camp     near_pines       층 2, 거리 38m, 1°에 가로 48·세로 51px (최소 24)
  ✓ forest   mid_ridge        층 1, 거리 140m, 1°에 가로 57·세로 64px (최소 12)
  ✓ forest   near_broad       층 2, 거리 28m, 1°에 가로 32·세로 34px (최소 24)
  ✓ valley   pano_peaks       층 0, 거리 270m, 1°에 가로 23·세로 23px (최소 8)
  ✓ sea      far_islands      층 0, 거리 280m, 1°에 가로 80·세로 78px (최소 8)
  ✓ village  pano_hills       층 0, 거리 270m, 1°에 가로 23·세로 23px (최소 8)
  ✓ city     far_city         층 1, 거리 260m, 1°에 가로 28·세로 31px (최소 12)
  ✓ cafe     far_city         층 1, 거리 74m, 1°에 가로 17·세로 20px (최소 12)
  ✓ gallery  pano_hills       층 0, 거리 270m, 1°에 가로 23·세로 23px (최소 8)
  ✓ home     mid_ridge        층 1, 거리 140m, 1°에 가로 80·세로 79px (최소 12)
  ✓ home     near_pines       층 2, 거리 30m, 1°에 가로 40·세로 41px (최소 24)

## 실사 무늬 크기 (Poly Haven 실제 크기 대비 앱에서 보이는 배율, 0.7~1.45 밖이면 !)

  ✓ camp     floor  grass        한 장 2.0m, 사진 실제 2.00×2.00m → 앱이 1.00배로 보임
  ✓ camp     prop   bark         한 장 0.8m, 사진 실제 1.00×1.00m → 앱이 0.80배로 보임
  ✓ camp     ground grass        한 장 2.2m, 사진 실제 2.00×2.00m → 앱이 1.10배로 보임
  ✓ forest   floor  moss         한 장 1.6m, 사진 실제 2.14×2.14m → 앱이 0.75배로 보임
  ✓ forest   prop   mossrock     한 장 2.1m, 사진 실제 3.00×3.00m → 앱이 0.70배로 보임
  ✓ forest   ground moss         한 장 2.0m, 사진 실제 2.14×2.14m → 앱이 0.93배로 보임
  ✓ valley   floor  pebble       한 장 1.7m, 사진 실제 2.16×2.16m → 앱이 0.79배로 보임
  ✓ valley   prop   rock         한 장 2.0m, 사진 실제 2.70×2.70m → 앱이 0.74배로 보임
  ✓ valley   ground pebble       한 장 1.8m, 사진 실제 2.16×2.16m → 앱이 0.83배로 보임
  ✓ sea      floor  sand         한 장 2.0m, 사진 실제 2.00×2.00m → 앱이 1.00배로 보임
  ✓ sea      ground sand         한 장 2.4m, 사진 실제 2.00×2.00m → 앱이 1.20배로 보임
  ✓ village  floor  dirt         한 장 1.8m, 사진 실제 2.07×2.07m → 앱이 0.87배로 보임
  ✓ village  ground grass        한 장 2.2m, 사진 실제 2.00×2.00m → 앱이 1.10배로 보임
  ✓ city     prop   concrete     한 장 2.2m, 사진 실제 3.00×3.00m → 앱이 0.73배로 보임
  ✓ cafe     floor  planks_dark  한 장 1.6m, 사진 실제 2.00×2.00m → 앱이 0.80배로 보임
  ✓ cafe     wall   brick        한 장 1.6m, 사진 실제 1.40×1.40m → 앱이 1.14배로 보임
  ✓ cafe     prop   walnut       한 장 0.8m, 사진 실제 1.00×1.00m → 앱이 0.80배로 보임
  ✓ gallery  ground grass        한 장 2.2m, 사진 실제 2.00×2.00m → 앱이 1.10배로 보임
  ✓ music    prop   walnut       한 장 0.8m, 사진 실제 1.00×1.00m → 앱이 0.80배로 보임
  ✓ home     floor  planks       한 장 1.6m, 사진 실제 1.34×1.34m → 앱이 1.19배로 보임
  ✓ home     prop   oak          한 장 0.9m, 사진 실제 1.00×1.00m → 앱이 0.90배로 보임
  ✓ home     ground moss         한 장 2.0m, 사진 실제 2.14×2.14m → 앱이 0.93배로 보임
  ✓ village  wall   house_stone  한 장 1.4m, 사진 실제 2.00×2.00m → 앱이 0.70배로 보임
  ✓ village  house  house_stone  한 장 2.5m, 사진 실제 2.00×2.00m → 앱이 1.25배로 보임
  ✓ village  house  house_stucco 한 장 2.5m, 사진 실제 3.00×3.00m → 앱이 0.83배로 보임
  ✓ village  house  house_plaster 한 장 2.5m, 사진 실제 2.00×2.00m → 앱이 1.25배로 보임
  ✓ village  house  brick        한 장 1.6m, 사진 실제 1.40×1.40m → 앱이 1.14배로 보임
  ✓ village  house  house_wood   한 장 1.0m, 사진 실제 1.00×1.00m → 앱이 1.00배로 보임
  ✓ village  plinth rock         한 장 2.4m, 사진 실제 2.70×2.70m → 앱이 0.89배로 보임
  ✓ sea      post   bark         한 장 0.8m, 사진 실제 1.00×1.00m → 앱이 0.80배로 보임
  ✓ valley   cliff  cliff        한 장 9.0m, 사진 실제 8.14×8.14m → 앱이 1.11배로 보임
  ✓ valley   fall   cliff        한 장 7.0m, 사진 실제 8.14×8.14m → 앱이 0.86배로 보임
  ✓ valley   talus  rock         한 장 3.0m, 사진 실제 2.70×2.70m → 앱이 1.11배로 보임

## 기기 해상도 미리보기 (1° 에 34px, 위: 수평 · 아래: 30° 올려다봄, 해 반대쪽)

- device_camp_afternoon.jpg
- device_camp_dusk.jpg
- device_forest_afternoon.jpg
- device_forest_dusk.jpg
- device_home_afternoon.jpg
- device_home_dusk.jpg
- device_valley_afternoon.jpg
- device_valley_dusk.jpg

- compare_cliff.jpg: 계곡 절벽 무늬 cliff_side 9.0m · marble_cliff_06 9.0m

## 장면 미리보기 (줄마다 장소, 왼쪽 = 해 쪽, 오른쪽 = 반대쪽)

- preview_morning.jpg: camp · forest · valley · sea · village · city
- preview_afternoon.jpg: camp · forest · valley · sea · village · city
- preview_dusk.jpg: camp · forest · valley · sea · village · city
- preview_night.jpg: camp · forest · valley · sea · village · city
- textures.jpg: 실사 무늬 bark, brick, cliff, concrete, dirt, fabric, grass, house_plaster, house_stone, house_stucco, house_wood, moss, mossrock, oak, pebble, planks, planks_dark, rock, sand, walnut
- cutouts.jpg: pine_branch, leaf_clump, palm_frond, barrier_camp, barrier_forest, barrier_valley, barrier_sea, barrier_village, barrier_city, far_city, far_city_night, far_islands, pano_hills, pano_peaks
- skies.jpg: sky_afternoon_clear, sky_afternoon_cloudy, sky_afternoon_overcast, sky_afternoon_storm, sky_dawn_clear, sky_dawn_cloudy, sky_dawn_overcast, sky_dawn_storm, sky_dusk_clear, sky_dusk_cloudy, sky_dusk_overcast, sky_dusk_storm, sky_morning_clear, sky_morning_cloudy, sky_morning_overcast, sky_morning_storm, sky_night_clear, sky_night_cloudy, sky_night_overcast, sky_night_storm
