// 上架用：只讀，把 App Store Connect 上「彈珠雞」的現況列出來（asc.yml 的 check）。
// 不改任何東西。空的欄位印「缺」，讀不到的印原因，照樣把其他的列完。
// 倉庫和 log 都是公開的，審核聯絡人只印有沒有，不印內容。
// 用法（環境變數）：ASC_KEY_ID、ASC_ISSUER_ID、ASC_KEY_P8_PATH、BUNDLE_ID
import { readFileSync } from "node:fs";
import { ascClient, env } from "./asc_api.mjs";

const bundleId = env("BUNDLE_ID");
const listing = JSON.parse(readFileSync(new URL("./asc_listing.json", import.meta.url), "utf8"));
const call = ascClient();

/// 讀一個端點。404 當成還沒設定；其他錯誤印出來，不吞掉。兩種都回 null。
async function read(label, path) {
  try {
    return await call("GET", path);
  } catch (error) {
    if (error.status !== 404) console.log(`  ！讀不到${label}：${error.message.slice(0, 600)}`);
    return null;
  }
}

/// 有分頁的清單，一路讀到最後一頁。
async function readAll(label, path) {
  const data = [];
  const included = [];
  for (let next = path; next; ) {
    const page = await read(label, next);
    if (!page) return null;
    data.push(...page.data);
    included.push(...(page.included ?? []));
    const url = page.links?.next ? new URL(page.links.next) : null;
    next = url && url.pathname + url.search;
  }
  return { data, included };
}

const show = (label, value) =>
  console.log(`  ${label}：${value === null || value === undefined || value === "" ? "缺" : value}`);
const length = (text) => (text ? `${text.length} 字` : null);
const stateOf = (item) => item.attributes.appVersionState ?? item.attributes.appStoreState ?? item.attributes.state;

const apps = await call("GET", `/v1/apps?filter[bundleId]=${encodeURIComponent(bundleId)}`);
const app = apps.data.find((item) => item.attributes.bundleId === bundleId);
if (!app) throw new Error(`App Store Connect 找不到 bundle id ${bundleId} 的 app`);
console.log(`== app：${app.attributes.name}（${app.id}）`);
show("主要語系", app.attributes.primaryLocale);
show("內容版權聲明", app.attributes.contentRightsDeclaration);

console.log("== app 資訊");
const infos = await read(
  "app 資訊",
  `/v1/apps/${app.id}/appInfos?include=primaryCategory,primarySubcategoryOne,primarySubcategoryTwo`,
);
for (const info of infos?.data ?? []) {
  console.log(`- 狀態 ${info.attributes.state ?? info.attributes.appStoreState}`);
  const category = (name) => info.relationships?.[name]?.data?.id;
  show("主類別", category("primaryCategory"));
  show("子類別", [category("primarySubcategoryOne"), category("primarySubcategoryTwo")].filter(Boolean).join("、"));
  const locs = await read("app 資訊語系", `/v1/appInfos/${info.id}/appInfoLocalizations`);
  for (const loc of locs?.data ?? []) {
    console.log(`  [${loc.attributes.locale}]`);
    show("  名稱", loc.attributes.name);
    show("  副標", loc.attributes.subtitle);
    show("  隱私政策網址", loc.attributes.privacyPolicyUrl);
  }
  const age = await read("年齡分級", `/v1/appInfos/${info.id}/ageRatingDeclaration`);
  if (age?.data) {
    const entries = Object.entries(age.data.attributes);
    const empty = entries.filter(([, value]) => value === null).map(([key]) => key);
    const notable = entries.filter(([, value]) => value !== null && value !== false && value !== "NONE");
    show("年齡分級", `填了 ${entries.length - empty.length}／${entries.length} 題`);
    console.log(`    不是「沒有」的：${notable.map(([key, value]) => `${key}=${value}`).join("、") || "沒有"}`);
    console.log(`    空的：${empty.join("、") || "沒有"}`);
  } else {
    show("年齡分級", null);
  }
}

console.log("== 版本");
const versions = await read("版本", `/v1/apps/${app.id}/appStoreVersions?filter[platform]=IOS&limit=10`);
if (versions && !versions.data.length) console.log("  一個版本都沒有");
for (const version of versions?.data ?? []) {
  const attrs = version.attributes;
  console.log(`- ${attrs.versionString} 狀態 ${stateOf(version)}`);
  show("發佈方式", attrs.releaseType);
  show("版權", attrs.copyright);
  const linked = await read("選用的建置", `/v1/appStoreVersions/${version.id}/build`);
  show("選用的建置", linked?.data?.attributes.version);
  const review = await read("審核資料", `/v1/appStoreVersions/${version.id}/appStoreReviewDetail`);
  const detail = review?.data?.attributes;
  const contact = ["contactFirstName", "contactLastName", "contactEmail", "contactPhone"];
  show("審核聯絡人", detail && contact.every((key) => detail[key]) ? "有" : "沒有（或不齊）");
  show("審核備註", length(detail?.notes));
  show("需要示範帳號", detail?.demoAccountRequired);
  if (review?.data) {
    const files = await read("審查附件", `/v1/appStoreReviewDetails/${review.data.id}/appStoreReviewAttachments`);
    const names = (files?.data ?? []).map((item) => item.attributes.fileName);
    console.log(`  審查附件：${names.join("、") || "沒有"}`);
  }
  const locs = await read("版本語系", `/v1/appStoreVersions/${version.id}/appStoreVersionLocalizations`);
  for (const loc of locs?.data ?? []) {
    const text = loc.attributes;
    console.log(`  [${text.locale}]`);
    show("  描述", length(text.description));
    show("  關鍵字", text.keywords);
    show("  宣傳文字", length(text.promotionalText));
    show("  支援網址", text.supportUrl);
    console.log(`    行銷網址：${text.marketingUrl || "沒有（可以不填）"}`);
    const sets = await read("截圖組", `/v1/appStoreVersionLocalizations/${loc.id}/appScreenshotSets`);
    if (sets && !sets.data.length) show("  截圖", null);
    for (const set of sets?.data ?? []) {
      const shots = await read("截圖", `/v1/appScreenshotSets/${set.id}/appScreenshots`);
      const pending = (shots?.data ?? []).filter((shot) => shot.attributes.assetDeliveryState?.state !== "COMPLETE");
      console.log(
        `    截圖 ${set.attributes.screenshotDisplayType}：${shots?.data.length ?? "?"} 張` +
          (pending.length ? `，其中 ${pending.length} 張 Apple 還沒處理好或失敗` : ""),
      );
    }
  }
}

console.log("== 最近 5 個建置");
const builds = await read(
  "建置",
  `/v1/builds?filter[app]=${app.id}&sort=-uploadedDate&limit=5&include=preReleaseVersion`,
);
const marketing = new Map((builds?.included ?? []).map((item) => [item.id, item.attributes.version]));
for (const build of builds?.data ?? []) {
  const attrs = build.attributes;
  console.log(
    `- ${marketing.get(build.relationships?.preReleaseVersion?.data?.id) ?? "?"}（${attrs.version}）` +
      `${attrs.processingState}，上傳 ${attrs.uploadedDate}，過期 ${attrs.expired}，用到要申報的加密 ${attrs.usesNonExemptEncryption ?? "沒回答"}`,
  );
}
if (builds && !builds.data.length) console.log("  沒有建置");

console.log("== 價格與地區");
const schedule = await read("價格表", `/v1/apps/${app.id}/appPriceSchedule?include=baseTerritory`);
if (schedule?.data) {
  const prices = await readAll(
    "價格",
    `/v1/appPriceSchedules/${schedule.data.id}/manualPrices?include=appPricePoint&limit=200`,
  );
  const values = (prices?.included ?? [])
    .filter((item) => item.type === "appPricePoints")
    .map((item) => Number(item.attributes.customerPrice));
  show("基準地區", schedule.data.relationships?.baseTerritory?.data?.id);
  show("價格", values.length ? (values.every((value) => value === 0) ? "免費" : values.join("、")) : null);
} else {
  show("價格", null);
}
const availability = await read("上架地區", `/v1/apps/${app.id}/appAvailabilityV2`);
if (availability?.data) {
  const list = await readAll(
    "地區清單",
    `/v2/appAvailabilities/${availability.data.id}/territoryAvailabilities?include=territory&limit=200`,
  );
  const open = list?.data.filter((item) => item.attributes.available).length;
  show("上架地區", list && `${open} 個有開（清單共 ${list.data.length} 個）`);
  show("之後新增的地區自動上架", availability.data.attributes.availableInNewTerritories);
} else {
  show("上架地區", null);
}

console.log("== 送審單");
const submissions = await read(
  "送審單",
  `/v1/reviewSubmissions?filter[app]=${app.id}&filter[platform]=IOS&limit=10`,
);
for (const item of submissions?.data ?? []) {
  console.log(`- ${item.id} 狀態 ${item.attributes.state}，送出時間 ${item.attributes.submittedDate ?? "還沒送"}`);
}
if (submissions && !submissions.data.length) console.log("  沒有送審單");

const todo = Object.keys(listing).filter((key) => JSON.stringify(listing[key]).includes("TODO"));
console.log("== 還要做的");
console.log(`  asc_listing.json 還是 TODO 的欄位：${todo.join("、") || "沒有"}`);
console.log("  App 隱私問卷沒有 API，這裡查不到。請到 App Store Connect 網頁的「App 隱私」填好並按「發佈」，沒發佈不能送審。");
console.log("check 到這裡，沒有改任何東西");
