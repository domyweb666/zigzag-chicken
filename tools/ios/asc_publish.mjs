// 上架用的寫入動作。先跑 asc_release.mjs（check）看現況再跑這支。要填的資料全在 asc_listing.json。
// 環境變數 MODE：
//   fill    文字、類別、年齡分級、版權、審核聯絡人與備註、價格（免費）、上架地區。
//           填完整份讀回來逐欄比對，有一欄不對就失敗。
//   media   store/6.9/ 的截圖（照檔名排序）傳到 APP_IPHONE_67，舊的先清空，等 Apple 處理完再讀回比對。
//           有 store/review.mp4 就當審查附件傳，同名的先換掉。
//   submit  送審。要給 BUILD_NUMBER。建置、版本號、文字、截圖全部對過才送出。
//   prepare 被退件後在網頁重送用：只換建置（BUILD_NUMBER）和審查備註，不送出。
// 給 Claude：submit 一定要多米當次明講「送審」才跑；fill、media、prepare 會改後台草稿，跑之前也要先問他。
// 重跑是安全的：已經有的照 json 更新，不會多建。出錯就停，不跳過。
// 倉庫和 log 都是公開的：審核聯絡人的姓名、電話、信箱不寫進檔案，也不印出來（錯誤訊息也不行）。
// 用法（環境變數）：ASC_KEY_ID、ASC_ISSUER_ID、ASC_KEY_P8_PATH、BUNDLE_ID、MODE、
//   BUILD_NUMBER（submit、prepare 必填）、REVIEW_CONTACT_JSON（選用，沒給就從同帳號另一個 app 帶）
import { createHash } from "node:crypto";
import { existsSync, readFileSync, readdirSync } from "node:fs";
import { ascClient, env } from "./asc_api.mjs";

const MODES = { fill, media, submit, prepare };
const DISPLAY_TYPE = "APP_IPHONE_67";
const SHOT_SIZES = ["1320x2868", "1290x2796"];
const REVIEW_VIDEO = "review.mp4";
const EDITABLE = ["PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED", "REJECTED", "METADATA_REJECTED", "INVALID_BINARY"];
const LIMITS = { subtitle: 30, keywords: 100, promotionalText: 170, description: 4000, reviewNotes: 4000 };
const CONTACT_FIELDS = ["contactFirstName", "contactLastName", "contactEmail", "contactPhone"];
// 年齡分級裡可以留空的欄位，其他空著就是 Apple 出了新題目
const AGE_OPTIONAL = ["kidsAgeBand", "developerAgeRatingInfoUrl"];

const here = (path) => new URL(path, import.meta.url);
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

let listing;
let call;
let app;

// ---------- 共用 ----------

function loadListing(needText) {
  const data = JSON.parse(readFileSync(here("./asc_listing.json"), "utf8"));
  if (!needText) return data;

  const todo = Object.keys(data).filter((key) => JSON.stringify(data[key]).includes("TODO"));
  if (todo.length) throw new Error(`asc_listing.json 還有欄位是 TODO，先填好：${todo.join("、")}`);
  for (const [key, value] of Object.entries(data)) {
    if (typeof value !== "string") continue;
    // 頭尾空白 Apple 可能會自己拿掉，先去掉，讀回來才比得對
    data[key] = value.replace(/\r\n/g, "\n").trim();
    const bad = data[key].match(/[▌⌄]/);
    if (bad) throw new Error(`${key} 裡有「${bad[0]}」，App Store 不收這個字`);
    if (!data[key] && key !== "marketingUrl") throw new Error(`${key} 是空的`);
  }
  for (const [key, limit] of Object.entries(LIMITS)) {
    if (!data[key] || data[key].length > limit) {
      throw new Error(`${key} 是空的或超過 ${limit} 字（現在 ${data[key]?.length ?? 0}）`);
    }
    console.log(`${key} ${data[key].length}／${limit} 字`);
  }
  // 豆鍵送審時踩到：審查備註的上限其實是 4000 bytes，中文一個字算 3
  const bytes = Buffer.byteLength(data.reviewNotes);
  if (bytes > LIMITS.reviewNotes) throw new Error(`reviewNotes 有 ${bytes} bytes，上限是 ${LIMITS.reviewNotes} bytes`);
  if (/\s/.test(data.keywords)) throw new Error("keywords 不能有空白，用半形逗號隔開");
  for (const key of ["privacyPolicyUrl", "supportUrl", "marketingUrl"]) {
    if (data[key] && !/^https:\/\/\S+$/.test(data[key])) throw new Error(`${key} 要是 https:// 開頭的網址`);
  }
  if (!["MANUAL", "AFTER_APPROVAL"].includes(data.releaseType)) {
    throw new Error("releaseType 只能是 MANUAL（通過後手動上架）或 AFTER_APPROVAL（通過後自動上架）");
  }
  return data;
}

function wantedBuild() {
  const wanted = (process.env.BUILD_NUMBER ?? "").trim();
  if (!/^\d+(\.\d+)*$/.test(wanted)) {
    throw new Error("要指定建置號（BUILD_NUMBER，TestFlight 括號裡的數字），不會自動挑最新的");
  }
  return wanted;
}

const ref = (type, id) => ({ data: { type, id } });

async function patch(type, id, attributes, relationships) {
  return call("PATCH", `/v1/${type}/${id}`, { data: { type, id, attributes, relationships } });
}

/// 讀單一資料。還沒建過（404 或 data 是空的）回 null。
async function getOne(path) {
  try {
    return (await call("GET", path))?.data ?? null;
  } catch (error) {
    if (error.status === 404) return null;
    throw error;
  }
}

/// 讀清單，有分頁就一路讀完。
async function getAll(path) {
  const data = [];
  const included = [];
  for (let next = path; next; ) {
    const page = await call("GET", next);
    data.push(...page.data);
    included.push(...(page.included ?? []));
    const url = page.links?.next ? new URL(page.links.next) : null;
    next = url && url.pathname + url.search;
  }
  return { data, included };
}

async function findApp(bundleId) {
  const list = await getAll(`/v1/apps?filter[bundleId]=${encodeURIComponent(bundleId)}`);
  const found = list.data.find((item) => item.attributes.bundleId === bundleId);
  if (!found) throw new Error(`找不到 bundle id ${bundleId} 的 app`);
  return found;
}

const stateOf = (item) => item.attributes.appVersionState ?? item.attributes.appStoreState;

/// 目前要處理的 iOS 版本。extraStates 給 submit 用：版本放進送審單、還沒送出就停住時，狀態是 READY_FOR_REVIEW。
async function currentVersion(extraStates = []) {
  const list = await getAll(`/v1/apps/${app.id}/appStoreVersions?filter[platform]=IOS&limit=50`);
  const usable = list.data.filter((item) => [...EDITABLE, ...extraStates].includes(stateOf(item)));
  const found = usable.find((item) => item.attributes.versionString === listing.versionString) ?? usable[0];
  if (found) {
    console.log(`版本 ${found.attributes.versionString}，狀態 ${stateOf(found)}`);
    return found;
  }
  if (!list.data.length) return null;
  const states = list.data.map((item) => `${item.attributes.versionString} ${stateOf(item)}`);
  throw new Error(`沒有可以改的版本：${states.join("、")}。已經在送審單裡的話，要先到後台把它移出或撤回`);
}

async function requireVersion(extraStates) {
  const version = await currentVersion(extraStates);
  if (!version) throw new Error("後台一個版本都沒有，先跑 fill");
  return version;
}

function requireSameVersionString(version) {
  if (version.attributes.versionString !== listing.versionString) {
    throw new Error(
      `後台的版本是 ${version.attributes.versionString}，asc_listing.json 寫 ${listing.versionString}，先跑 fill`,
    );
  }
}

/// 沒上架的那份 app 資訊（上架後會有兩份，架上的那份不能改）。
async function editableInfo() {
  const infos = await getAll(
    `/v1/apps/${app.id}/appInfos?include=primaryCategory,primarySubcategoryOne,primarySubcategoryTwo`,
  );
  const live = ["READY_FOR_DISTRIBUTION", "READY_FOR_SALE", "REPLACED_WITH_NEW_INFO"];
  const info = infos.data.find((item) => !live.includes(item.attributes.state ?? item.attributes.appStoreState));
  if (!info) throw new Error("找不到可以改的 app 資訊");
  return info;
}

async function localization(path, label) {
  const list = await getAll(path);
  const found = list.data.find((item) => item.attributes.locale === listing.locale);
  if (!found) throw new Error(`${label}沒有 ${listing.locale} 語系`);
  return found;
}

const infoLocalization = (info) => localization(`/v1/appInfos/${info.id}/appInfoLocalizations`, "app 資訊");
const versionLocalization = (version) =>
  localization(`/v1/appStoreVersions/${version.id}/appStoreVersionLocalizations`, "版本");
const reviewDetailOf = (version) => getOne(`/v1/appStoreVersions/${version.id}/appStoreReviewDetail`);

// ---------- fill ----------

async function fill() {
  if (app.attributes.primaryLocale !== listing.locale) {
    throw new Error(`後台的主要語系是 ${app.attributes.primaryLocale}，不是 ${listing.locale}，先到網頁改`);
  }
  let version = await currentVersion();
  // 開始寫之前先確定拿得到聯絡人，免得填一半才停
  const contact = await reviewContact(version);

  if (!version) {
    const created = await call("POST", "/v1/appStoreVersions", {
      data: {
        type: "appStoreVersions",
        attributes: { platform: "IOS", versionString: listing.versionString },
        relationships: { app: ref("apps", app.id) },
      },
    });
    version = created.data;
    console.log(`後台沒有版本，建了 ${listing.versionString}`);
  } else if (version.attributes.versionString !== listing.versionString) {
    await patch("appStoreVersions", version.id, { versionString: listing.versionString });
    console.log(`版本號 ${version.attributes.versionString} 改成 ${listing.versionString}`);
  }
  await patch("appStoreVersions", version.id, {
    copyright: listing.copyright,
    releaseType: listing.releaseType,
  });
  await setIdfa(version);

  await patch("apps", app.id, { contentRightsDeclaration: listing.contentRightsDeclaration });
  const info = await editableInfo();
  await patch("appInfos", info.id, undefined, {
    primaryCategory: ref("appCategories", listing.primaryCategory),
    primarySubcategoryOne: ref("appCategories", listing.primarySubcategoryOne),
    primarySubcategoryTwo: ref("appCategories", listing.primarySubcategoryTwo),
  });
  await patch("appInfoLocalizations", (await infoLocalization(info)).id, {
    subtitle: listing.subtitle,
    privacyPolicyUrl: listing.privacyPolicyUrl,
  });
  const age = await getOne(`/v1/appInfos/${info.id}/ageRatingDeclaration`);
  if (!age) throw new Error("讀不到年齡分級問卷");
  // Apple 加了新題目時這裡會回 409 並寫出缺哪一欄，補進 asc_listing.json 的 ageRating 就好
  await patch("ageRatingDeclarations", age.id, listing.ageRating);

  const texts = {
    description: listing.description,
    keywords: listing.keywords,
    supportUrl: listing.supportUrl,
    promotionalText: listing.promotionalText,
  };
  if (listing.marketingUrl) texts.marketingUrl = listing.marketingUrl;
  await patch("appStoreVersionLocalizations", (await versionLocalization(version)).id, texts);
  console.log("版權、類別、年齡分級、文字都寫了");

  await writeReviewDetail(version, contact);
  await setFree();
  await setTerritories();

  // 價格和地區寫完，Apple 有時要一下子才讀得到新的
  let bad = [];
  for (let round = 0; round < 6; round++) {
    if (round) await sleep(10_000);
    bad = await compareText(version.id);
    if (!bad.length) break;
  }
  report(bad, "文字與設定");
  console.log("fill 完成，讀回來全部一致。還沒送審。App 隱私問卷要到網頁填");
}

/// 有沒有用廣告識別碼。API 已經拿掉這欄就不管；還在但不給改，印警告不擋。
async function setIdfa(version) {
  if (!("usesIdfa" in version.attributes) || version.attributes.usesIdfa === listing.usesIdfa) return;
  try {
    await patch("appStoreVersions", version.id, { usesIdfa: listing.usesIdfa });
  } catch (error) {
    if (![400, 409, 422].includes(error.status)) throw error;
    console.log(`::warning::usesIdfa 改不動，送審前到網頁看一下：${error.message.slice(0, 600)}`);
  }
}

const completeContact = (attributes) => CONTACT_FIELDS.every((key) => attributes?.[key]);
const pickContact = (attributes) => Object.fromEntries(CONTACT_FIELDS.map((key) => [key, attributes[key]]));

/// 審核聯絡人：先看 REVIEW_CONTACT_JSON，沒有就從同帳號另一個 app 最近的版本帶。只印有沒有。
async function reviewContact(version) {
  const raw = process.env.REVIEW_CONTACT_JSON;
  if (raw) {
    let given;
    try {
      given = JSON.parse(raw);
    } catch {
      // 不能用原本的錯誤訊息，裡面會帶到內容
      throw new Error("REVIEW_CONTACT_JSON 不是有效的 JSON");
    }
    const contact = {
      contactFirstName: given?.firstName,
      contactLastName: given?.lastName,
      contactEmail: given?.email,
      contactPhone: given?.phone,
    };
    if (!completeContact(contact)) throw new Error("REVIEW_CONTACT_JSON 要有 firstName、lastName、email、phone");
    console.log("審核聯絡人：有（從 secret）");
    return contact;
  }
  const other = await findApp(listing.reviewContactFromBundleId);
  const versions = await getAll(`/v1/apps/${other.id}/appStoreVersions?filter[platform]=IOS&limit=50`);
  const newestFirst = versions.data.sort((a, b) =>
    (b.attributes.createdDate ?? "").localeCompare(a.attributes.createdDate ?? ""),
  );
  for (const item of newestFirst) {
    const detail = await reviewDetailOf(item);
    if (completeContact(detail?.attributes)) {
      console.log("審核聯絡人：有（從另一個 app 帶）");
      return pickContact(detail.attributes);
    }
  }
  const mine = version && (await reviewDetailOf(version));
  if (completeContact(mine?.attributes)) {
    console.log("審核聯絡人：有（後台原本就填好的）");
    return pickContact(mine.attributes);
  }
  throw new Error("審核聯絡人：沒有。放 REVIEW_CONTACT_JSON 這個 secret，或到網頁填好再跑");
}

async function writeReviewDetail(version, contact) {
  const attributes = { ...contact, demoAccountRequired: false, notes: listing.reviewNotes };
  const current = await reviewDetailOf(version);
  try {
    if (current) {
      await patch("appStoreReviewDetails", current.id, attributes);
    } else {
      await call("POST", "/v1/appStoreReviewDetails", {
        data: {
          type: "appStoreReviewDetails",
          attributes,
          relationships: { appStoreVersion: ref("appStoreVersions", version.id) },
        },
      });
    }
  } catch (error) {
    // Apple 的錯誤訊息可能會引用填進去的電話或信箱，只留錯誤代碼和欄位名
    const parts = [...error.message.matchAll(/"(?:code|pointer)"\s*:\s*"([\w./-]+)"/g)].map((match) => match[1]);
    throw new Error(`審核資料寫不進去（${error.status ?? "連線失敗"}）：${parts.join("、") || "沒有更多資訊"}`);
  }
  console.log("審核聯絡人與備註寫了");
}

/// 價格表現在是不是「基準地區對、全部 0 元」。
async function isFree() {
  const schedule = await getOne(`/v1/apps/${app.id}/appPriceSchedule?include=baseTerritory`);
  if (!schedule || schedule.relationships?.baseTerritory?.data?.id !== listing.baseTerritory) return false;
  const prices = await getAll(`/v1/appPriceSchedules/${schedule.id}/manualPrices?include=appPricePoint&limit=200`);
  const points = prices.included.filter((item) => item.type === "appPricePoints");
  return points.length > 0 && points.every((item) => Number(item.attributes.customerPrice) === 0);
}

/// 免費也要設價格：找基準地區 0 元那一格，其他地區 Apple 照著算。
async function setFree() {
  if (await isFree()) {
    console.log("價格：已經是免費");
    return;
  }
  const points = await getAll(
    `/v1/apps/${app.id}/appPricePoints?filter[territory]=${listing.baseTerritory}&limit=200`,
  );
  const free = points.data.find((item) => Number(item.attributes.customerPrice) === 0);
  if (!free) throw new Error("找不到 0 元的價位");
  await call("POST", "/v1/appPriceSchedules", {
    data: {
      type: "appPriceSchedules",
      relationships: {
        app: ref("apps", app.id),
        baseTerritory: ref("territories", listing.baseTerritory),
        manualPrices: { data: [{ type: "appPrices", id: "${free}" }] },
      },
    },
    included: [
      {
        type: "appPrices",
        id: "${free}",
        attributes: { startDate: null },
        relationships: { appPricePoint: ref("appPricePoints", free.id) },
      },
    ],
  });
  console.log("價格：設成免費");
}

/// 目前的上架地區。還沒設過回 null。byTerritory：地區代號 → { id, available }
async function readAvailability() {
  const current = await getOne(`/v1/apps/${app.id}/appAvailabilityV2`);
  if (!current) return null;
  const list = await getAll(
    `/v2/appAvailabilities/${current.id}/territoryAvailabilities?include=territory&limit=200`,
  );
  const byTerritory = new Map(
    list.data.map((item) => [
      item.relationships?.territory?.data?.id,
      { id: item.id, available: item.attributes.available },
    ]),
  );
  if (byTerritory.has(undefined)) throw new Error("上架地區清單沒有附地區代號，不敢動");
  return { inNew: current.attributes.availableInNewTerritories, byTerritory };
}

/// 該不該開：Apple 的全部地區，扣掉 excludedTerritories。
async function wantedTerritories() {
  const { data } = await getAll("/v1/territories?limit=200");
  const known = new Set(data.map((item) => item.id));
  const missing = listing.excludedTerritories.filter((id) => !known.has(id));
  const wanted = new Map([...known].map((id) => [id, !listing.excludedTerritories.includes(id)]));
  return { wanted, missing };
}

async function setTerritories() {
  const { wanted, missing } = await wantedTerritories();
  if (missing.length) {
    console.log(`::warning::排除清單裡這些代號 Apple 的地區表沒有（沒有就不會上架，確認不是打錯）：${missing.join("、")}`);
  }
  const current = await readAvailability();
  if (!current || current.inNew !== listing.availableInNewTerritories) {
    // 「之後新增的地區」這個開關沒有 PATCH，只能整份重送
    const entries = [...wanted];
    try {
      await call("POST", "/v2/appAvailabilities", {
        data: {
          type: "appAvailabilities",
          attributes: { availableInNewTerritories: listing.availableInNewTerritories },
          relationships: {
            app: ref("apps", app.id),
            territoryAvailabilities: {
              data: entries.map(([id]) => ({ type: "territoryAvailabilities", id: `\${${id}}` })),
            },
          },
        },
        included: entries.map(([id, available]) => ({
          type: "territoryAvailabilities",
          id: `\${${id}}`,
          attributes: { available },
          relationships: { territory: ref("territories", id) },
        })),
      });
    } catch (error) {
      if (!current) throw error;
      throw new Error(
        `上架地區設過了，「之後新增的地區自動上架」用 API 改不動，到網頁的「定價與供應狀況」改完再跑一次：${error.message}`,
      );
    }
  } else {
    for (const [id, available] of wanted) {
      const item = current.byTerritory.get(id);
      if (item && item.available !== available) {
        await patch("territoryAvailabilities", item.id, { available });
        console.log(`  ${id} 改成${available ? "上架" : "不上架"}`);
      }
    }
  }
  console.log(`上架地區：${[...wanted.values()].filter(Boolean).length} 個`);
}

// ---------- 讀回比對 ----------

const sameUrl = (a, b) => (a ?? "").replace(/\/$/, "") === (b ?? "").replace(/\/$/, "");

/// 文字與設定全部重讀一次，回傳對不上的欄位名。不印內容（審核資料不能進 log）。
async function compareText(versionId) {
  const bad = [];
  const check = (label, ok) => {
    if (!ok) bad.push(label);
  };
  const version = await getOne(`/v1/appStoreVersions/${versionId}`);
  for (const key of ["versionString", "copyright", "releaseType"]) {
    check(key, version.attributes[key] === listing[key]);
  }
  const freshApp = await getOne(`/v1/apps/${app.id}`);
  check("contentRightsDeclaration", freshApp.attributes.contentRightsDeclaration === listing.contentRightsDeclaration);

  const info = await editableInfo();
  for (const key of ["primaryCategory", "primarySubcategoryOne", "primarySubcategoryTwo"]) {
    check(key, info.relationships?.[key]?.data?.id === listing[key]);
  }
  const infoText = (await infoLocalization(info)).attributes;
  check("subtitle", infoText.subtitle === listing.subtitle);
  check("privacyPolicyUrl", sameUrl(infoText.privacyPolicyUrl, listing.privacyPolicyUrl));

  const age = (await getOne(`/v1/appInfos/${info.id}/ageRatingDeclaration`))?.attributes ?? {};
  for (const [key, value] of Object.entries(listing.ageRating)) check(`ageRating.${key}`, age[key] === value);
  const unanswered = Object.keys(age).filter((key) => age[key] === null && !AGE_OPTIONAL.includes(key));
  if (unanswered.length) console.log(`::warning::年齡分級有空的欄位，可能是新題目：${unanswered.join("、")}`);

  const text = (await versionLocalization(version)).attributes;
  for (const key of ["description", "keywords", "promotionalText"]) check(key, text[key] === listing[key]);
  check("supportUrl", sameUrl(text.supportUrl, listing.supportUrl));
  if (listing.marketingUrl) check("marketingUrl", sameUrl(text.marketingUrl, listing.marketingUrl));

  const detail = (await reviewDetailOf(version))?.attributes;
  check("reviewNotes", detail?.notes === listing.reviewNotes);
  check("審核聯絡人", completeContact(detail));
  check("demoAccountRequired", detail?.demoAccountRequired === false);

  check("價格", await isFree());
  const { wanted } = await wantedTerritories();
  const availability = await readAvailability();
  check("之後新增的地區", availability?.inNew === listing.availableInNewTerritories);
  const wrong = [...wanted].filter(([id, on]) => (availability?.byTerritory.get(id)?.available ?? false) !== on);
  check(`上架地區（${wrong.map(([id]) => id).slice(0, 10).join("、")}）`, !wrong.length);
  return bad;
}

function report(bad, label) {
  if (bad.length) throw new Error(`${label}讀回來有 ${bad.length} 項對不上：${bad.join("、")}`);
  console.log(`${label}：讀回來一致`);
}

// ---------- media ----------

/// 讀圖檔標頭，回傳 { size: "寬x高", alpha }。
function imageInfo(name, bytes) {
  if (bytes.length > 26 && bytes.readUInt32BE(0) === 0x89504e47) {
    let alpha = [4, 6].includes(bytes[25]);
    for (let at = 8; at + 8 <= bytes.length; at += bytes.readUInt32BE(at) + 12) {
      if (bytes.toString("latin1", at + 4, at + 8) === "tRNS") alpha = true;
    }
    return { size: `${bytes.readUInt32BE(16)}x${bytes.readUInt32BE(20)}`, alpha };
  }
  if (bytes.length > 4 && bytes.readUInt16BE(0) === 0xffd8) {
    for (let at = 2; at + 9 < bytes.length; ) {
      if (bytes[at] !== 0xff) break;
      const marker = bytes[at + 1];
      if (marker === 0xff) {
        at += 1;
        continue;
      }
      // SOF0 到 SOF15 記著寬高；C4、C8、CC 是別的東西
      if (marker >= 0xc0 && marker <= 0xcf && ![0xc4, 0xc8, 0xcc].includes(marker)) {
        return { size: `${bytes.readUInt16BE(at + 7)}x${bytes.readUInt16BE(at + 5)}`, alpha: false };
      }
      at += 2 + bytes.readUInt16BE(at + 2);
    }
  }
  throw new Error(`${name} 不是看得懂的 JPG 或 PNG`);
}

const md5 = (bytes) => createHash("md5").update(bytes).digest("hex");

/// 讀本機截圖並先檢查，照檔名排序。
function localShots() {
  const dir = here("./store/6.9/");
  if (!existsSync(dir)) throw new Error("沒有 tools/ios/store/6.9 這個資料夾");
  const names = readdirSync(dir).sort();
  const files = names.filter((name) => /\.(jpg|png)$/i.test(name));
  const ignored = names.filter((name) => !files.includes(name));
  if (ignored.length) console.log(`::warning::store/6.9 裡這些不是 jpg 或 png，不會傳：${ignored.join("、")}`);
  if (files.length < 1 || files.length > 10) throw new Error(`store/6.9 要有 1 到 10 張圖，現在 ${files.length} 張`);
  return files.map((name) => {
    const bytes = readFileSync(new URL(encodeURIComponent(name), dir));
    const { size, alpha } = imageInfo(name, bytes);
    if (!SHOT_SIZES.includes(size)) throw new Error(`${name} 是 ${size}，要 ${SHOT_SIZES.join(" 或 ")}`);
    if (alpha) throw new Error(`${name} 有透明度，App Store 不收，轉成不透明的 PNG 或 JPG`);
    return { name, bytes };
  });
}

/// Apple 的上傳三步：登記檔名與大小、照給的切片傳上去、回報傳完加 MD5。
async function upload(type, { name, bytes }, relationships) {
  const reserved = await call("POST", `/v1/${type}`, {
    data: { type, attributes: { fileName: name, fileSize: bytes.length }, relationships },
  });
  for (const operation of reserved.data.attributes.uploadOperations) {
    const headers = Object.fromEntries((operation.requestHeaders ?? []).map((item) => [item.name, item.value]));
    const body = bytes.subarray(operation.offset, operation.offset + operation.length);
    const response = await fetch(operation.url, { method: operation.method, headers, body });
    if (!response.ok) throw new Error(`上傳 ${name} 回 ${response.status}`);
  }
  await patch(type, reserved.data.id, { uploaded: true, sourceFileChecksum: md5(bytes) });
  console.log(`傳了 ${name}（${bytes.length} bytes）`);
  return reserved.data.id;
}

/// 等 Apple 把傳上去的檔處理完，最多 10 分鐘。
async function waitComplete(type, ids) {
  let waiting = ids;
  for (let round = 0; round < 60; round++) {
    if (round) await sleep(10_000);
    const still = [];
    for (const id of waiting) {
      const { attributes } = await getOne(`/v1/${type}/${id}`);
      const delivery = attributes.assetDeliveryState;
      if (delivery?.state === "FAILED") {
        throw new Error(`Apple 處理 ${attributes.fileName} 失敗：${JSON.stringify(delivery.errors)}。修好重跑 media`);
      }
      if (delivery?.state !== "COMPLETE") still.push(id);
    }
    waiting = still;
    if (!waiting.length) return;
  }
  throw new Error(`等了 10 分鐘，還有 ${waiting.length} 個檔 Apple 沒處理完。晚點重跑 media`);
}

async function screenshotSet(loc) {
  const sets = await getAll(`/v1/appStoreVersionLocalizations/${loc.id}/appScreenshotSets?limit=50`);
  return sets.data.find((item) => item.attributes.screenshotDisplayType === DISPLAY_TYPE);
}

/// 後台的截圖跟本機的張數、順序、內容都一樣，而且都處理完了。回傳對不上的地方。
async function compareShots(version, shots) {
  const set = await screenshotSet(await versionLocalization(version));
  if (!set) return [`沒有 ${DISPLAY_TYPE} 截圖組`];
  const remote = (await getAll(`/v1/appScreenshotSets/${set.id}/appScreenshots?limit=50`)).data;
  if (remote.length !== shots.length) return [`後台 ${remote.length} 張，本機 ${shots.length} 張`];
  return shots
    .filter(({ name, bytes }, index) => {
      const { fileName, fileSize, sourceFileChecksum, assetDeliveryState } = remote[index].attributes;
      const same = fileName === name && fileSize === bytes.length;
      const sameSum = !sourceFileChecksum || sourceFileChecksum === md5(bytes);
      return !(same && sameSum && assetDeliveryState?.state === "COMPLETE");
    })
    .map(({ name }) => name);
}

async function media() {
  const shots = localShots();
  const videoPath = here(`./store/${REVIEW_VIDEO}`);
  const video = existsSync(videoPath) ? { name: REVIEW_VIDEO, bytes: readFileSync(videoPath) } : null;
  console.log(`本機截圖 ${shots.length} 張，審查影片：${video ? "有" : "沒有"}`);

  const version = await requireVersion();
  const detail = video && (await reviewDetailOf(version));
  if (video && !detail) throw new Error("審查影片要掛在審核資料底下，先跑 fill");

  const loc = await versionLocalization(version);
  let set = await screenshotSet(loc);
  if (set) {
    // 一組最多 10 張，新舊放不下，所以先清空
    const old = (await getAll(`/v1/appScreenshotSets/${set.id}/appScreenshots?limit=50`)).data;
    for (const shot of old) await call("DELETE", `/v1/appScreenshots/${shot.id}`);
    console.log(`清掉舊截圖 ${old.length} 張`);
  } else {
    const created = await call("POST", "/v1/appScreenshotSets", {
      data: {
        type: "appScreenshotSets",
        attributes: { screenshotDisplayType: DISPLAY_TYPE },
        relationships: { appStoreVersionLocalization: ref("appStoreVersionLocalizations", loc.id) },
      },
    });
    set = created.data;
  }
  const ids = [];
  for (const shot of shots) {
    ids.push(await upload("appScreenshots", shot, { appScreenshotSet: ref("appScreenshotSets", set.id) }));
  }
  await waitComplete("appScreenshots", ids);
  await call("PATCH", `/v1/appScreenshotSets/${set.id}/relationships/appScreenshots`, {
    data: ids.map((id) => ({ type: "appScreenshots", id })),
  });
  report(await compareShots(version, shots), "截圖");

  if (video) {
    const path = `/v1/appStoreReviewDetails/${detail.id}/appStoreReviewAttachments?limit=50`;
    for (const item of (await getAll(path)).data) {
      if (item.attributes.fileName === video.name) await call("DELETE", `/v1/appStoreReviewAttachments/${item.id}`);
    }
    const id = await upload("appStoreReviewAttachments", video, {
      appStoreReviewDetail: ref("appStoreReviewDetails", detail.id),
    });
    await waitComplete("appStoreReviewAttachments", [id]);
  }
  console.log("media 完成。還沒送審");
}

// ---------- 建置 ----------

/// 找指定的建置並檢查能不能送：版本號一樣、處理好了、沒過期、加密問題答過。
async function findBuild(wanted) {
  const list = await getAll(
    `/v1/builds?filter[app]=${app.id}&filter[version]=${encodeURIComponent(wanted)}&include=preReleaseVersion&limit=50`,
  );
  const marketing = new Map(list.included.map((item) => [item.id, item.attributes.version]));
  const versionOf = (build) => marketing.get(build.relationships?.preReleaseVersion?.data?.id);
  const build = list.data.find((item) => versionOf(item) === listing.versionString);
  if (!build) {
    const others = list.data.map((item) => versionOf(item) ?? "?").join("、");
    throw new Error(
      others
        ? `建置 ${wanted} 的版本號是 ${others}，不是 ${listing.versionString}。export_presets.cfg 的 short_version 要一樣`
        : `找不到建置 ${wanted}`,
    );
  }
  const { processingState, expired, usesNonExemptEncryption } = build.attributes;
  if (processingState !== "VALID") throw new Error(`建置 ${wanted} 是 ${processingState}，要 VALID 才能送`);
  if (expired) throw new Error(`建置 ${wanted} 過期了，要重新上傳`);
  if (usesNonExemptEncryption === null || usesNonExemptEncryption === undefined) {
    throw new Error(`建置 ${wanted} 的加密問題沒回答，到網頁的 TestFlight 頁答完再送`);
  }
  return build;
}

const linkedBuild = (version) => getOne(`/v1/appStoreVersions/${version.id}/build`);

async function selectBuild(version, build) {
  if ((await linkedBuild(version))?.id !== build.id) {
    await patch("appStoreVersions", version.id, undefined, { build: ref("builds", build.id) });
    if ((await linkedBuild(version))?.id !== build.id) throw new Error("建置沒有換成功");
  }
  console.log(`建置：${listing.versionString}（${build.attributes.version}）`);
}

// ---------- prepare ----------

async function prepare() {
  const version = await requireVersion();
  requireSameVersionString(version);
  const build = await findBuild(wantedBuild());
  const detail = await reviewDetailOf(version);
  if (!detail) throw new Error("還沒有審核資料，先跑 fill");
  await selectBuild(version, build);
  await patch("appStoreReviewDetails", detail.id, { notes: listing.reviewNotes });
  if ((await reviewDetailOf(version)).attributes.notes !== listing.reviewNotes) throw new Error("審查備註沒有換成功");
  console.log("建置和審查備註換好了，沒有送出。到網頁的送審單按「重新提交至 App 審查」");
}

// ---------- submit ----------

async function submit() {
  // 上次放進送審單後、送出前停住的話，版本會是 READY_FOR_REVIEW，讓它接著送
  const version = await requireVersion(["READY_FOR_REVIEW"]);
  requireSameVersionString(version);
  const build = await findBuild(wantedBuild());
  if (stateOf(version) === "READY_FOR_REVIEW" && (await linkedBuild(version))?.id !== build.id) {
    throw new Error("版本已經在送審單裡，選的是別的建置，現在改不了。到網頁把它移出送審單再跑");
  }
  report(await compareText(version.id), "文字與設定");
  report(await compareShots(version, localShots()), "截圖");
  await checkUrls();
  await selectBuild(version, build);

  // 被退過的版本還綁在舊送審單上，放不進新單（ITEM_PART_OF_ANOTHER_SUBMISSION），要重送舊的那張。
  // 人蔘修煉 2026-12-13 踩到。
  const unresolved = await submissionsIn("UNRESOLVED_ISSUES");
  if (unresolved.length) {
    console.log(`重送被退的送審單 ${unresolved[0].id}`);
    await send(unresolved[0].id);
    return;
  }
  const submission = await openSubmission();
  await addVersion(submission.id, version.id);
  await send(submission.id);
}

/// 隱私政策和支援網址打不開會被退件。403、429 可能只是擋機器，印警告就好。
async function checkUrls() {
  for (const key of ["privacyPolicyUrl", "supportUrl", "marketingUrl"]) {
    if (!listing[key]) continue;
    const status = await fetch(listing[key], { signal: AbortSignal.timeout(30_000) }).then(
      (response) => response.status,
      () => 0,
    );
    if ([401, 403, 429].includes(status)) console.log(`::warning::${key} 回 ${status}，自己用瀏覽器確認打得開`);
    else if (status < 200 || status >= 300) throw new Error(`${key} 打不開（${status || "連不上"}）：${listing[key]}`);
  }
  console.log("網址都打得開");
}

async function submissionsIn(state) {
  const path = `/v1/reviewSubmissions?filter[app]=${app.id}&filter[platform]=IOS&filter[state]=${state}&limit=10`;
  return (await getAll(path)).data;
}

/// 還沒送出的送審單沿用（上次跑到一半留下的），沒有就建一張。
async function openSubmission() {
  const [open] = await submissionsIn("READY_FOR_REVIEW");
  if (open) {
    console.log(`沿用還沒送出的送審單 ${open.id}`);
    return open;
  }
  const created = await call("POST", "/v1/reviewSubmissions", {
    data: {
      type: "reviewSubmissions",
      attributes: { platform: "IOS" },
      relationships: { app: ref("apps", app.id) },
    },
  });
  console.log(`建了送審單 ${created.data.id}`);
  return created.data;
}

async function addVersion(submissionId, versionId) {
  const items = await getAll(`/v1/reviewSubmissions/${submissionId}/items?include=appStoreVersion&limit=50`);
  const active = items.data.filter((item) => item.attributes?.state !== "REMOVED");
  const mine = active.filter((item) => item.relationships?.appStoreVersion?.data?.id === versionId);
  if (active.length > mine.length) throw new Error("送審單裡還有別的東西，不敢一起送。到網頁看過、移掉再跑");
  if (mine.length) {
    console.log("版本已經在送審單裡");
    return;
  }
  await call("POST", "/v1/reviewSubmissionItems", {
    data: {
      type: "reviewSubmissionItems",
      relationships: {
        reviewSubmission: ref("reviewSubmissions", submissionId),
        appStoreVersion: ref("appStoreVersions", versionId),
      },
    },
  });
  console.log("版本放進送審單");
}

/// 送出，並確認狀態真的變成等待審查。
async function send(submissionId) {
  await patch("reviewSubmissions", submissionId, { submitted: true });
  let state;
  for (let round = 0; round < 6; round++) {
    if (round) await sleep(5_000);
    state = (await getOne(`/v1/reviewSubmissions/${submissionId}`)).attributes.state;
    if (["WAITING_FOR_REVIEW", "IN_REVIEW", "COMPLETING", "COMPLETE"].includes(state)) {
      console.log(`送審了，狀態 ${state}`);
      return;
    }
  }
  throw new Error(`按了送出，但送審單狀態還是 ${state}，到網頁確認`);
}

// ---------- 從這裡開始跑（要放最後，上面的 const 才都準備好） ----------

try {
  const mode = env("MODE");
  if (!Object.hasOwn(MODES, mode)) throw new Error(`MODE 只能是 ${Object.keys(MODES).join("、")}，收到 ${mode}`);
  const bundleId = env("BUNDLE_ID");
  if (mode === "submit" || mode === "prepare") wantedBuild();
  listing = loadListing(mode !== "media");
  call = ascClient();
  app = await findApp(bundleId);
  console.log(`app：${app.attributes.name}（${app.id}）`);
  await MODES[mode]();
} catch (error) {
  console.error(`::error::${error.message}`);
  process.exitCode = 1;
}
