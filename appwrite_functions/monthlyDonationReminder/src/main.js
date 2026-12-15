/**
 * Monthly Donation Reminder Function
 *
 * Sends localized push notifications to active members:
 *  - Once before the end of the month (configurable days before month-end, default 1 day before)
 *  - Twice in the new month at configurable intervals (default 1st & 10th)
 *
 * If a member has already completed a verified donation in the current month,
 * they do NOT receive a donation prompt — instead they receive a warm localized
 * "Thank you for donating for the ministry this month!" notification (once per month).
 *
 * SDK note: written for node-appwrite ^22.1.3 using the object form.
 */

const sdk = require('node-appwrite');
const { Client, Users, Messaging, Databases, Query, ID } = sdk;

const NOTIFICATION_MESSAGES = {
  en: {
    title: 'Ministry Support Reminder',
    body: (name, isEndOfMonth) => isEndOfMonth
      ? `Dear ${name}, as this month draws to a close, thank you for standing with us. Tap if you would like to support the ministry before month-end.`
      : `Dear ${name}, a new month is here! Your support enables us to spread the Gospel and serve our community. Tap to give today.`,
    action: 'Give Now',
  },
  yo: {
    title: 'Itaniji Iranlowo fun Ise Ihin Rere',
    body: (name, isEndOfMonth) => isEndOfMonth
      ? `Olùfẹ́ ${name}, bí oṣù yìí ti ń parí lọ, o ṣeun fún ìtìlẹ́yìn rẹ. Tẹ ibí bí o bá fẹ́ ṣe ìtọrẹ fún iṣẹ́ ìhìnrere.`
      : `${name}, Olùfẹ́. Oṣù tuntun ti bẹ̀rẹ̀! Atìlẹ́yìn rẹ ń fún wa lágbára láti tàn Ìròyìn Ayọ̀ kálẹ̀. Tẹ ibí láti ṣe ìtọrẹ lónìí.`,
    action: 'Fi Ore Ranse',
  },
  ig: {
    title: 'Ncheta Inye Aka na Ozi Oma',
    body: (name, isEndOfMonth) => isEndOfMonth
      ? `Ndeewo ${name}, ka onwa a na-eru n'isi njedebe, daalu maka nkwado gi. Tapa ebe a ma o buru na i choro inye onyinye maka ozi oma.`
      : `Ndeewo ${name}, onwa ohuru amalitela! Inye aka gi na-enyere anyi aka isa Ozi Oma. Tapa ebe a ka i nye onyinye gi taa.`,
    action: 'Nye Onyinye Taa',
  },
  ha: {
    title: 'Tuna Maza da Tallafin Bada Wata',
    body: (name, isEndOfMonth) => isEndOfMonth
      ? `Barka ${name}, yayin da wannan wata ke karewa, mun gode da goyon bayan ku. Danna nan idan kuna son tallafawa hidimar.`
      : `Barka da sabon wata ${name}! Tallafin ku yana taimaka mana wajen yada Linjila da hidimta wa al'umma. Danna nan don ba da gudummawa a yau.`,
    action: 'Ba da gudummawa',
  },
};

function formatCurrencyAmount(amount, currency = 'NGN') {
  const cur = String(currency || 'NGN').trim().toUpperCase();
  const num = Number(amount) || 0;
  const formatted = Number.isInteger(num)
    ? num.toLocaleString('en-US')
    : num.toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
  if (cur === 'NGN') return `₦${formatted}`;
  if (cur === 'USD') return `$${formatted}`;
  return `${cur} ${formatted}`;
}

function buildDonorSummaryText(summary) {
  if (!summary) return '';
  const totalParts = Object.entries(summary.totalsByCurrency)
    .filter(([, amt]) => amt > 0)
    .map(([cur, amt]) => formatCurrencyAmount(amt, cur));
  if (totalParts.length === 0) return '';

  const splitParts = [];
  for (const [designation, curMap] of Object.entries(summary.byDesignation)) {
    for (const [cur, amt] of Object.entries(curMap)) {
      if (amt > 0) {
        splitParts.push(`${formatCurrencyAmount(amt, cur)} (${designation})`);
      }
    }
  }

  const totalLabel = totalParts.join(' + ');
  if (splitParts.length > 1) {
    return `${splitParts.join(', ')} — Total: ${totalLabel}`;
  }
  if (splitParts.length === 1) {
    return `${splitParts[0]} (Total: ${totalLabel})`;
  }
  return `Total: ${totalLabel}`;
}

const THANK_YOU_MESSAGES = {
  en: {
    title: 'Thank You for Giving This Month',
    body: (name, summaryText) => summaryText
      ? `Dear ${name}, thank you for donating this month: ${summaryText}. Your generosity is advancing the Gospel and blessing lives.`
      : `Dear ${name}, thank you for donating for the ministry this month! Your generosity is advancing the Gospel and blessing lives.`,
    action: 'View Impact',
  },
  yo: {
    title: 'O Seun fun Itore Osu Yii',
    body: (name, summaryText) => summaryText
      ? `Olùfẹ́ ${name}, o ṣeun fún ìtọrẹ oṣù yìí: ${summaryText}. Ìtìlẹ́yìn rẹ ń mú ìbùkún wá.`
      : `Olùfẹ́ ${name}, o ṣeun gan-an fún ìtọrẹ tí o ṣe fún iṣẹ́ ìhìnrere ní oṣù yìí! Ìfẹ́ àti ìtìlẹ́yìn rẹ ń mú ìbùkún wá.`,
    action: 'Wo Ise Wa',
  },
  ig: {
    title: 'Daalu Maka Onyinye Gi n\'Onwa A',
    body: (name, summaryText) => summaryText
      ? `Ndeewo ${name}, daalu maka onyinye gi n'onwa a: ${summaryText}. Obi oma gi na-agbasa Ozi Oma.`
      : `Ndeewo ${name}, daalu nke ukwuu maka onyinye i nyere maka ozi oma n'onwa a! Obi oma gi na-agbasa Ozi Oma.`,
    action: 'Lee Oru Anyi',
  },
  ha: {
    title: 'Mun Gode da Gudummawar Wannan Wata',
    body: (name, summaryText) => summaryText
      ? `Barka ${name}, mun gode da gudummawar wannan wata: ${summaryText}. Alherin ku na ciyar da aikin gaba.`
      : `Barka ${name}, mun gode kwarai da gudummawar da kuka bayar ga hidimar a wannan wata! Alherin ku na ciyar da aikin gaba.`,
    action: 'Duba Ayyuka',
  },
};

function getLocalizedMessage(languageCode, isThankYou = false) {
  const code = (languageCode || 'en').toLowerCase().split('-')[0];
  const map = isThankYou ? THANK_YOU_MESSAGES : NOTIFICATION_MESSAGES;
  return map[code] || map.en;
}

// Main function handler — called by Appwrite runtime on schedule or manual trigger.
module.exports = async ({ req, res, log, error }) => {
  const APPWRITE_ENDPOINT =
    process.env.APPWRITE_FUNCTION_API_ENDPOINT ||
    process.env.APPWRITE_ENDPOINT ||
    'https://api.alivenigeria.org/v1';
  const APPWRITE_PROJECT_ID =
    process.env.APPWRITE_FUNCTION_PROJECT_ID ||
    process.env.APPWRITE_PROJECT_ID ||
    '6a3bef53002f5090dedf';
  const APPWRITE_API_KEY =
    process.env.APPWRITE_FUNCTION_API_KEY ||
    process.env.APPWRITE_API_KEY ||
    req.headers['x-appwrite-key'];
  const DATABASE_ID = process.env.APPWRITE_DATABASE_ID || '6a089307002e54291a32';
  const APP_SETTINGS_COLLECTION_ID = process.env.APP_SETTINGS_COLLECTION_ID || 'app_settings';

  // Deep-link target inside the ALIVE Nigeria app.
  const DONATION_DEEP_LINK = 'https://app.alivenigeria.org/donate';

  if (!APPWRITE_API_KEY) {
    error('APPWRITE_API_KEY is not set. Aborting.');
    return res.json({ ok: false, message: 'Server misconfiguration: missing API key.' }, 500);
  }

  const client = new Client()
    .setEndpoint(APPWRITE_ENDPOINT)
    .setProject(APPWRITE_PROJECT_ID)
    .setKey(APPWRITE_API_KEY);

  const users = new Users(client);
  const messaging = new Messaging(client);
  const databases = new Databases(client);

  const NOTIFICATION_SETTINGS_COLLECTION_ID =
    process.env.NOTIFICATION_SETTINGS_COLLECTION_ID || 'notification_settings';

  // ── 1. Load the admin flag and the legacy shared opt-out list ─────────────
  //
  // Opt-outs are now stored per user in notification_settings
  // (monthly_reminder_opt_out), which is what the app writes. That is the
  // authoritative source and is checked per user below.
  //
  // The shared app_settings/monthly_reminder_optouts document is still read as
  // a fallback for anyone opted out before the per-user column existed. It is
  // not written by the app, so treat it as read-only and do not expect it to
  // grow.
  let optedOutUserIds = new Set();
  let reminderEnabled = true;
  let dayOfMonth = 1;
  let secondDayOfMonth = 10;
  let endOfMonthEnabled = true;
  let endOfMonthDaysBefore = 1;
  let hourWat = 9;
  let userToggleEnabled = false;
  try {
    const settingsDoc = await databases.getDocument(
      DATABASE_ID,
      APP_SETTINGS_COLLECTION_ID,
      'monthly_reminder',
    );
    const raw = settingsDoc?.value ?? settingsDoc?.data?.value;
    const parsed = typeof raw === 'string' ? JSON.parse(raw) : raw;
    if (typeof parsed?.enabled === 'boolean') {
      reminderEnabled = parsed.enabled;
    }
    const rawDay = Number(parsed?.day_of_month);
    if (Number.isFinite(rawDay) && rawDay >= 1) {
      dayOfMonth = Math.min(28, Math.max(1, Math.trunc(rawDay)));
    }
    if (parsed?.second_day_of_month !== undefined) {
      const rawSecond = Number(parsed.second_day_of_month);
      if (Number.isFinite(rawSecond) && rawSecond >= 0) {
        secondDayOfMonth = Math.min(28, Math.max(0, Math.trunc(rawSecond)));
      }
    }
    if (typeof parsed?.end_of_month_enabled === 'boolean') {
      endOfMonthEnabled = parsed.end_of_month_enabled;
    }
    if (parsed?.end_of_month_days_before !== undefined) {
      const rawBefore = Number(parsed.end_of_month_days_before);
      if (Number.isFinite(rawBefore) && rawBefore >= 0) {
        endOfMonthDaysBefore = Math.min(7, Math.max(0, Math.trunc(rawBefore)));
      }
    }
    const rawHour = Number(parsed?.hour_wat);
    if (Number.isFinite(rawHour) && rawHour >= 0) {
      hourWat = Math.min(23, Math.max(0, Math.trunc(rawHour)));
    }
    userToggleEnabled = parsed?.user_toggle_enabled === true;
  } catch (e) {
    if (e?.code !== 404) error(`Warning: could not read the monthly_reminder flag: ${e?.message}`);
  }
  log(
    `Monthly reminder config: enabled=${reminderEnabled}, day_1=${dayOfMonth}, day_2=${secondDayOfMonth}, eom=${endOfMonthEnabled} (-${endOfMonthDaysBefore}d), hour_wat=${hourWat}, user_toggle_enabled=${userToggleEnabled}`,
  );

  let forceRun = false;
  try {
    const body = typeof req?.body === 'string' && req.body.trim()
      ? JSON.parse(req.body)
      : req?.body;
    forceRun = body?.force === true;
  } catch (_) {}

  const isScheduledTrigger = req?.headers?.['x-appwrite-trigger'] === 'schedule';
  const callerUserId = String(req?.headers?.['x-appwrite-user-id'] || '').trim();

  // Security: only Appwrite scheduler or an authenticated Admin/Super Admin may run this job
  if (!isScheduledTrigger) {
    if (!callerUserId) {
      return res.json({ error: 'Unauthorized: scheduled or admin execution only.' }, 401);
    }
    let isAdmin = false;
    try {
      const caller = await users.get(callerUserId);
      const labels = Array.isArray(caller.labels) ? caller.labels.map((l) => String(l).toLowerCase()) : [];
      if (labels.some((l) => ['admin', 'super_admin'].includes(l))) isAdmin = true;
    } catch (_) {}
    if (!isAdmin) {
      try {
        const uDoc = await databases.getDocument(DATABASE_ID, '6a08943100226f5b4963', callerUserId);
        const approvalStatus = String(uDoc?.approval_status || '').trim().toLowerCase();
        const isApprovedActive =
          uDoc?.is_archived !== true &&
          uDoc?.is_approved === true &&
          (approvalStatus === '' || approvalStatus === 'approved');
        const r = String(uDoc?.role || '').toLowerCase();
        if (isApprovedActive && (uDoc?.is_admin === true || ['admin', 'super_admin'].includes(r))) {
          isAdmin = true;
        }
      } catch (_) {}
    }
    if (!isAdmin) {
      return res.json({ error: 'Forbidden: admin access required.' }, 403);
    }
  }

  if (!reminderEnabled && !forceRun) {
    const summary = {
      ok: true,
      skipped: true,
      reason: 'disabled',
      timestamp: new Date().toISOString(),
    };
    log(`Skipping monthly reminder: ${JSON.stringify(summary)}`);
    return res.json(summary);
  }

  // Nigeria WAT is UTC+1 year-round (no DST).
  const watNow = new Date(Date.now() + 60 * 60 * 1000);
  const watYear = watNow.getUTCFullYear();
  const watMonth = watNow.getUTCMonth();
  const watDay = watNow.getUTCDate();
  const watHour = watNow.getUTCHours();
  const daysInMonth = new Date(Date.UTC(watYear, watMonth + 1, 0)).getUTCDate();
  const endOfMonthTargetDay = Math.max(1, daysInMonth - endOfMonthDaysBefore);
  const isEndOfMonthSlot = endOfMonthEnabled && watDay === endOfMonthTargetDay;
  const isFirstNewMonthSlot = watDay === Math.min(dayOfMonth, daysInMonth);
  const isSecondNewMonthSlot =
    secondDayOfMonth > 0 && watDay === Math.min(secondDayOfMonth, daysInMonth);
  const isMatchingDay =
    isEndOfMonthSlot || isFirstNewMonthSlot || isSecondNewMonthSlot;

  if (isScheduledTrigger && !forceRun) {
    if (!isMatchingDay || watHour !== hourWat) {
      const summary = {
        ok: true,
        skipped: true,
        reason: 'schedule_mismatch',
        configuredDay1: dayOfMonth,
        configuredDay2: secondDayOfMonth,
        endOfMonthTargetDay: endOfMonthEnabled ? endOfMonthTargetDay : null,
        configuredHourWat: hourWat,
        currentWatDay: watDay,
        currentWatHour: watHour,
        timestamp: new Date().toISOString(),
      };
      log(`Skipping scheduled run: ${JSON.stringify(summary)}`);
      return res.json(summary);
    }
  }

  try {
    const settingsDoc = await databases.getDocument(
      DATABASE_ID,
      APP_SETTINGS_COLLECTION_ID,
      'monthly_reminder_optouts',
    );
    const raw = settingsDoc?.value ?? settingsDoc?.data?.value;
    const list = Array.isArray(raw)
      ? raw
      : typeof raw === 'string'
      ? JSON.parse(raw)
      : [];
    optedOutUserIds = new Set(list);
    log(`Loaded ${optedOutUserIds.size} legacy opt-out user id(s).`);
  } catch (e) {
    // If document does not exist yet, no one opted out this way — carry on.
    if (e?.code !== 404) {
      error(`Warning: Could not load legacy opt-out list: ${e?.message}`);
    }
  }

  // Per-user opt-out helper reading notification_settings
  async function isOptedOutPerUser(userId, checkMonthlyToggle) {
    try {
      const doc = await databases.getDocument(DATABASE_ID, NOTIFICATION_SETTINGS_COLLECTION_ID, userId);
      if (doc?.push_notifications_enabled === false) return true;
      if (checkMonthlyToggle && doc?.monthly_reminder_opt_out === true) return true;
      return false;
    } catch (_) {
      return false;
    }
  }

  // ── 2. Load verified donors for the current WAT month ──────────────────────
  const DONATION_RECORDS_COLLECTION_ID =
    process.env.APPWRITE_DONATION_RECORDS_COLLECTION_ID || 'donation_records';
  const monthStartIso = new Date(
    Date.UTC(watYear, watMonth, 1, 0, 0, 0) - 60 * 60 * 1000,
  ).toISOString();
  const monthEndIso = new Date(
    Date.UTC(watYear, watMonth + 1, 1, 0, 0, 0) - 60 * 60 * 1000,
  ).toISOString();
  const monthKey = `${watYear}-${String(watMonth + 1).padStart(2, '0')}`;
  const thankYouDocId = `monthly_thankyou_${monthKey}`;

  const monthlyDonorUserIds = new Set();
  const monthlyDonorEmails = new Set();
  const donorSummaries = new Map();
  const processedDonationIds = new Set();

  function addDonationToSummary(key, currency, amount, designation) {
    if (!key) return;
    let entry = donorSummaries.get(key);
    if (!entry) {
      entry = { totalsByCurrency: {}, byDesignation: {} };
      donorSummaries.set(key, entry);
    }
    entry.totalsByCurrency[currency] =
      (entry.totalsByCurrency[currency] || 0) + amount;
    if (!entry.byDesignation[designation]) {
      entry.byDesignation[designation] = {};
    }
    entry.byDesignation[designation][currency] =
      (entry.byDesignation[designation][currency] || 0) + amount;
  }

  function extractSplitsFromRecord(dDoc, totalAmount) {
    let meta = {};
    try {
      meta = typeof dDoc?.metadata === 'string'
        ? JSON.parse(dDoc.metadata)
        : (dDoc?.metadata && typeof dDoc.metadata === 'object' ? dDoc.metadata : {});
    } catch (_) {
      meta = {};
    }
    const rawAllocations =
      meta?.allocations || meta?.fund_allocations || meta?.splits || meta?.items;
    if (Array.isArray(rawAllocations) && rawAllocations.length > 0) {
      const parsed = rawAllocations
        .map((item) => {
          const label = String(
            item?.designation || item?.purpose || item?.title || item?.name || '',
          ).trim();
          const amt = Number(item?.amount ?? item?.value ?? 0);
          return label && Number.isFinite(amt) && amt > 0 ? { label, amt } : null;
        })
        .filter(Boolean);
      if (parsed.length > 0) return parsed;
    }

    const fundDesignations = Array.isArray(meta?.fund_designations)
      ? meta.fund_designations.map((s) => String(s || '').trim()).filter(Boolean)
      : [];
    if (fundDesignations.length > 1 && totalAmount > 0) {
      const perItem = Number((totalAmount / fundDesignations.length).toFixed(2));
      return fundDesignations.map((label) => ({ label, amt: perItem }));
    }

    const singleLabel = String(
      dDoc?.purpose ||
        dDoc?.project_title ||
        meta?.fund_designation ||
        fundDesignations[0] ||
        'Ministry Support',
    )
      .replace(/^Split donation:\s*/i, '')
      .trim() || 'Ministry Support';
    return [{ label: singleLabel, amt: totalAmount }];
  }

  try {
    let dCursor = null;
    do {
      const dQueries = [
        Query.greaterThanEqual('$createdAt', monthStartIso),
        Query.lessThan('$createdAt', monthEndIso),
        Query.limit(100),
      ];
      if (dCursor) dQueries.push(Query.cursorAfter(dCursor));
      const dPage = await databases.listDocuments(
        DATABASE_ID,
        DONATION_RECORDS_COLLECTION_ID,
        dQueries,
      );
      if (!dPage.documents.length) break;
      for (const dDoc of dPage.documents) {
        if (processedDonationIds.has(dDoc.$id)) continue;
        const status = String(dDoc?.status || '').trim().toLowerCase();
        if (['verified', 'success', 'completed', 'paid'].includes(status)) {
          processedDonationIds.add(dDoc.$id);
          const uid = String(dDoc?.user_id || '').trim();
          const email = String(
            dDoc?.donor_email || dDoc?.user_email || dDoc?.email || '',
          )
            .trim()
            .toLowerCase();
          const currency = String(dDoc?.currency || 'NGN').trim().toUpperCase();
          const rawAmount = Number(dDoc?.amount);
          const amount =
            Number.isFinite(rawAmount) && rawAmount > 0
              ? rawAmount
              : (Number(dDoc?.amount_kobo) || 0) / 100;
          const splits = extractSplitsFromRecord(dDoc, amount);

          if (uid && uid !== 'guest') {
            monthlyDonorUserIds.add(uid);
            for (const sp of splits) {
              addDonationToSummary(`uid:${uid}`, currency, sp.amt, sp.label);
            }
          }
          if (email) {
            monthlyDonorEmails.add(email);
            if (!uid || uid === 'guest') {
              for (const sp of splits) {
                addDonationToSummary(`email:${email}`, currency, sp.amt, sp.label);
              }
            }
          }
        }
      }
      dCursor = dPage.documents.at(-1)?.$id ?? null;
    } while (dCursor);
    log(
      `Loaded ${monthlyDonorUserIds.size} donor user IDs and ${monthlyDonorEmails.size} donor emails for ${monthKey}.`,
    );
  } catch (e) {
    error(`Warning: Could not load monthly donors for ${monthKey}: ${e?.message}`);
  }

  // Track which donors already received this month's thank-you so they are
  // thanked once rather than repeated across multiple reminder slots.
  const alreadyThankedIds = new Set();
  try {
    const tyDoc = await databases.getDocument(
      DATABASE_ID,
      APP_SETTINGS_COLLECTION_ID,
      thankYouDocId,
    );
    const raw = tyDoc?.value ?? tyDoc?.data?.value;
    const list = Array.isArray(raw)
      ? raw
      : typeof raw === 'string'
      ? JSON.parse(raw)
      : [];
    for (const id of list) alreadyThankedIds.add(String(id));
  } catch (e) {
    if (e?.code !== 404) {
      error(`Warning: Could not load ${thankYouDocId}: ${e?.message}`);
    }
  }

  // ── 3. Page through all registered users ──────────────────────────────────
  let cursor = null;
  let totalSent = 0;
  let totalThankYous = 0;
  let totalSkipped = 0;
  let totalErrors = 0;
  const newlyThankedIds = [];

  log('Starting monthly donation reminder dispatch...');

  do {
    const queries = [Query.limit(100)];
    if (cursor) queries.push(Query.cursorAfter(cursor));

    const page = await users.list(queries);
    if (!page.users.length) break;

    for (const user of page.users) {
      if (user.$id === 'guest_push_devices') {
        totalSkipped++;
        continue;
      }

      let optedOut = optedOutUserIds.has(user.$id);
      if (!optedOut) {
        optedOut = await isOptedOutPerUser(user.$id, userToggleEnabled);
      }
      if (optedOut) {
        totalSkipped++;
        continue;
      }

      const userEmail = String(user.email || '').trim().toLowerCase();
      const donatedThisMonth =
        monthlyDonorUserIds.has(user.$id) ||
        (userEmail.length > 0 && monthlyDonorEmails.has(userEmail));

      if (donatedThisMonth && alreadyThankedIds.has(user.$id)) {
        totalSkipped++;
        continue;
      }

      const lang = user.prefs?.language || user.prefs?.locale || 'en';
      const messages = getLocalizedMessage(lang, donatedThisMonth);
      const displayName = user.name?.split(' ')[0] || 'Friend';
      const summaryObj =
        donorSummaries.get(`uid:${user.$id}`) ||
        (userEmail ? donorSummaries.get(`email:${userEmail}`) : null);
      const summaryText = donatedThisMonth ? buildDonorSummaryText(summaryObj) : '';
      const bodyText = donatedThisMonth
        ? messages.body(displayName, summaryText)
        : messages.body(displayName, isEndOfMonthSlot && !isFirstNewMonthSlot);

      try {
        await messaging.createPush({
          messageId: ID.unique(),
          title: messages.title,
          body: bodyText,
          topics: [],
          users: [user.$id],
          targets: [],
          data: {
            route: '/donate',
            url: DONATION_DEEP_LINK,
            action: messages.action,
            thank_you: donatedThisMonth ? 'true' : 'false',
          },
          action: DONATION_DEEP_LINK,
          icon: 'ic_notification',
          sound: 'default',
          color: '#0F9A07',
          tag: donatedThisMonth
            ? 'monthly_donation_thankyou'
            : 'monthly_donation_reminder',
          draft: false,
        });
        totalSent++;
        if (donatedThisMonth) {
          totalThankYous++;
          alreadyThankedIds.add(user.$id);
          newlyThankedIds.push(user.$id);
        }
      } catch (sendErr) {
        error(`Failed to send notification to user ${user.$id}: ${sendErr?.message}`);
        totalErrors++;
      }
    }

    cursor = page.users.at(-1)?.$id ?? null;
    log(`Processed batch of ${page.users.length}. Sent: ${totalSent} (Thank-yous: ${totalThankYous}), Skipped: ${totalSkipped}, Errors: ${totalErrors}`);
  } while (cursor);

  if (newlyThankedIds.length > 0) {
    try {
      const encodedThanked = JSON.stringify(Array.from(alreadyThankedIds));
      try {
        await databases.updateDocument(
          DATABASE_ID,
          APP_SETTINGS_COLLECTION_ID,
          thankYouDocId,
          { value: encodedThanked, setting_value: encodedThanked },
        );
      } catch (uErr) {
        if (uErr?.code === 404) {
          await databases.createDocument(
            DATABASE_ID,
            APP_SETTINGS_COLLECTION_ID,
            thankYouDocId,
            {
              key: thankYouDocId,
              setting_key: thankYouDocId,
              value: encodedThanked,
              setting_value: encodedThanked,
            },
          );
        } else {
          throw uErr;
        }
      }
    } catch (e) {
      error(`Warning: Could not persist ${thankYouDocId}: ${e?.message}`);
    }
  }

  const summary = {
    ok: true,
    sent: totalSent,
    thankYous: totalThankYous,
    skipped: totalSkipped,
    errors: totalErrors,
    slot: isEndOfMonthSlot
      ? 'end_of_month'
      : isSecondNewMonthSlot
      ? 'new_month_2'
      : 'new_month_1',
    timestamp: new Date().toISOString(),
  };
  log(`Monthly donation reminder complete: ${JSON.stringify(summary)}`);
  return res.json(summary);
};

