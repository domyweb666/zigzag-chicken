# 第一次送 TestFlight：多米要親手做的三件事

打包在 GitHub 的雲端 Mac 上跑，流程在 `.github/workflows/ios.yml`，跟小朋友下樓梯、蘿蔔旅行同一套，不用自己的 Mac。下面三件要登入 Apple 或碰到金鑰，只有你能做。

## 一、登記 App ID

1. 開 https://developer.apple.com/account/resources/identifiers/list ，按「+」，選 App IDs、App。
2. Description 填 `Zigzag Chicken`。
3. Bundle ID 選 Explicit，填 `org.domyweb.zigzagchicken`。送出第一版之後不能改。
4. Capabilities 不用勾，Continue、Register。

## 二、在 App Store Connect 建 app 記錄

1. 開 https://appstoreconnect.apple.com/apps ，按「+」、New App，勾 iOS。
2. Name 填 `彈珠雞`，被用掉了就換一個，上架前還能改。
3. Primary Language 選 Chinese (Traditional)，Bundle ID 選 `org.domyweb.zigzagchicken`。
4. SKU 填 `chicken-ios`，User Access 選 Full Access，Create。
5. 類別選遊戲，不要勾兒童類別。

## 三、放六個 secrets

開 https://github.com/domyweb666/zigzag-chicken/settings/secrets/actions ，按 New repository secret，一個一個加。跟蘿蔔旅行那個 repo 放的一模一樣：`APPLE_DIST_P12_BASE64`、`APPLE_DIST_P12_PASSWORD`、`APPLE_TEAM_ID`、`ASC_PRIVATE_KEY`、`ASC_KEY_ID`、`ASC_ISSUER_ID`。GitHub 不給人讀出來，要從你電腦上原本的檔案再放一次。

## 之後每出一版

1. 改 `testflight_notes.txt` 的測試說明，提交。
2. 跑 `bash tools/ios/publish.sh "這版改了什麼" tf-1`。標籤下一版用 tf-2，不能重複。

不要直接 `git push`：這台電腦的歷史裡有不能公開的音檔，發布腳本只放打包要用的檔案，音檔先加密。直接推會被 `.githooks/pre-push` 擋下。解音檔的密碼在 `.secrets/audio.key`（不進版本庫），GitHub 的 `AUDIO_KEY` 是同一個，Claude 會放。

版號在 `export_presets.cfg` 的 `short_version`。

廣告從 2026-12-24 起用你 AdMob 帳號的正式編號：兩個廣告單元在 `features/ads/ads_player.gd`，App ID 在 `project.godot` 的 `admob/general/ios/app_id`。TestFlight 上看到的是真廣告，不要點。
