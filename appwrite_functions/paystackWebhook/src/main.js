import crypto from 'node:crypto';
import { Client, Databases, ID } from 'node-appwrite';

// Branding assets used across all outbound emails.
// SVG renders in most clients; the text heading below acts as a fallback
// for clients (e.g. some Gmail clients) that strip SVG images.
const ALIVE_LOGO_URL =
  process.env.ALIVE_LOGO_URL ||
  'https://app.alivenigeria.org/assets/assets/images/alive_logo.svg';
const ALIVE_APP_URL = process.env.ALIVE_APP_URL || 'https://app.alivenigeria.org';

// Display names for the client's `DonationType` enum values, used as the
// receipt fallback when a donor gives without picking a project.
// Keep in sync with `DonationType.typeDisplayName` in
// lib/models/donation_models.dart and DONATION_TYPE_LABELS in
// paystackPayments/src/main.js.
//
// 'ministrySupport' is intentionally absent (retired; see the other map).
const DONATION_TYPE_LABELS = {
  tractProduction: 'Tract Production',
  generalSupport: 'General Support',
  appMaintenance: 'App Maintenance',
};

/**
 * Escapes text destined for an HTML email body. The purpose string can come
 * from donor/admin supplied metadata, so it must never be interpolated raw.
 */
function escapeHtml(value) {
  return String(value ?? '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

/**
 * Resolves the donation's purpose (what the gift was designated toward).
 *
 * Shared by the receipt email and the stored donation record so the two can
 * never disagree. Mirrors the precedence in `paystackPayments` and in
 * `appwrite_admin_export_service.dart` (`_resolvePurpose`).
 */
function resolvePurposeFromMetadata(meta) {
  const m = meta || {};
  const text = (v) => (typeof v === 'string' ? v.trim() : '');

  const split = Array.isArray(m.fund_designations)
    ? m.fund_designations.map(text).filter(Boolean)
    : [];
  if (split.length > 1) return 'Split donation: ' + split.join(', ');
  if (split.length === 1) return split[0];

  const designation = text(m.fund_designation);
  if (designation && !/^split:/i.test(designation)) return designation;

  const projectTitle = text(m.project_title);
  if (projectTitle) return projectTitle;

  const typeLabel = DONATION_TYPE_LABELS[text(m.donation_type)];
  if (typeLabel) return typeLabel;

  const projectId = text(m.project_id);
  // Last resort: prettify the slug so it is still meaningful.
  return projectId
    ? projectId.replace(/_/g, ' ').replace(/\b\w/g, (c) => c.toUpperCase())
    : 'General Support';
}

async function sendDonationReceipt(paymentData) {
  const email = paymentData.customer && paymentData.customer.email;
  if (!email) return;

  const amount = (paymentData.amount / 100).toLocaleString();
  const currency = paymentData.currency || 'NGN';
  const reference = paymentData.reference;
  const date = new Date(paymentData.paid_at || Date.now()).toLocaleDateString('en-NG', { year: 'numeric', month: 'long', day: 'numeric' });

  const donorName = (paymentData.metadata && paymentData.metadata.donor_name)
    ? paymentData.metadata.donor_name
    : (paymentData.customer && paymentData.customer.first_name
      ? paymentData.customer.first_name
      : 'Donor');
  const paymentMethod = paymentData.channel || 'card';

  // Resolve the donation's purpose the same way `paystack_payments` does, so
  // both receipts agree. Previously this just prettified the raw project_id
  // slug (e.g. "impact_hub_center" -> "Impact Hub Center") and fell back to
  // "General Mission Fund", which ignored the donor's actual designation.
  const meta = paymentData.metadata || {};
  const splitDesignations = Array.isArray(meta.fund_designations)
    ? meta.fund_designations.map(d => String(d || '').trim()).filter(Boolean)
    : [];
  const designation = String(meta.fund_designation || '').trim();
  const projectTitle = String(meta.project_title || '').trim();
  const projectId = String(meta.project_id || '').trim();
  const typeLabel = DONATION_TYPE_LABELS[String(meta.donation_type || '').trim()];

  let projectName;
  if (splitDesignations.length > 1) {
    projectName = 'Split donation: ' + splitDesignations.join(', ');
  } else if (splitDesignations.length === 1) {
    projectName = splitDesignations[0];
  } else if (designation && !/^split:/i.test(designation)) {
    projectName = designation;
  } else if (projectTitle) {
    projectName = projectTitle;
  } else if (typeLabel) {
    projectName = typeLabel;
  } else {
    // Last resort: prettify the slug so it is still meaningful on the receipt.
    projectName = projectId
      ? projectId.replace(/_/g, ' ').replace(/\b\w/g, c => c.toUpperCase())
      : 'General Support';
  }

  // Detect Paystack test/sandbox transactions so test receipts are clearly
  // watermarked and never CC'd into the live ministry finance inbox.
  const isTestPayment =
    paymentData.domain === 'test' ||
    meta.domain === 'test' ||
    meta.is_test === true ||
    meta.is_test === 'true' ||
    meta.mode === 'test';

  // This value can originate in donor/admin supplied metadata.
  const safeProjectName = escapeHtml(projectName);
  const safeDonorName = escapeHtml(donorName);
  const safeCurrency = escapeHtml(currency);
  const safeAmount = escapeHtml(amount);
  const safeReference = escapeHtml(reference);
  const safeDate = escapeHtml(date);
  const safePaymentMethod = escapeHtml(paymentMethod);

  const testBanner = isTestPayment
    ? '<div style="background: #fff5f5; border: 2px solid #c53030; color: #9b2c2c; padding: 12px 16px; border-radius: 8px; margin-bottom: 20px; text-align: center; font-family: Arial, sans-serif; font-size: 13px;"><strong>TEST TRANSACTION &mdash; NOT A REAL PAYMENT</strong><br/>This receipt was generated in Paystack Test Mode. No real money was charged, this gift is excluded from live totals, and it is not valid for tax filing.</div>'
    : '';
  const modeRow = isTestPayment
    ? '<tr><td style="padding: 10px; border: 1px solid #e2e8f0; background: #fff5f5; color: #9b2c2c;"><strong>Mode</strong></td><td style="padding: 10px; border: 1px solid #e2e8f0; background: #fff5f5; color: #9b2c2c;"><strong>TEST / SANDBOX (No real charge)</strong></td></tr>'
    : '';
  const receiptTitle = isTestPayment ? '[TEST] Donation Receipt - ALIVE Nigeria' : 'Donation Receipt - ALIVE Nigeria';
  const receiptSubtitle = isTestPayment
    ? '<p style="color: #c53030; font-weight: bold; margin: 4px 0;">TEST Donation Receipt (Sandbox Mode)</p><p style="color: #9b2c2c; font-size: 12px; margin: 4px 0;">Not valid for tax filing &mdash; test mode only</p>'
    : '<p style="color: #666; margin: 4px 0;">Official Donation Receipt</p><p style="color: #999; font-size: 12px; margin: 4px 0;">Valid for tax filing purposes</p>';
  const introLine = isTestPayment
    ? 'This confirms your <strong>TEST</strong> donation flow with ALIVE Nigeria (sandbox mode &mdash; no real charge occurred). Your test gift of <strong>' + safeCurrency + ' ' + safeAmount + '</strong> was designated to <strong>' + safeProjectName + '</strong>. Below are the details:'
    : 'Thank you for your generous donation to ALIVE Nigeria. Your contribution is making a difference. Your gift of <strong>' + safeCurrency + ' ' + safeAmount + '</strong> was designated to <strong>' + safeProjectName + '</strong>. Below are the details of your donation:';
  const footerCopy = isTestPayment
    ? 'This is a <strong>TEST</strong> receipt generated in sandbox mode. No real funds were transferred. If you have any questions, contact us at <a href="mailto:app@alivenigeria.org">app@alivenigeria.org</a>.'
    : 'This receipt confirms your donation to ALIVE Nigeria. Please retain this for your tax records. If you have any questions, contact us at <a href="mailto:app@alivenigeria.org">app@alivenigeria.org</a>.';

  const splitRow =
    splitDesignations.length > 1
      ? (() => {
          const major = Number(paymentData.amount || 0) / 100;
          const share = (major / splitDesignations.length).toLocaleString(undefined, {
            minimumFractionDigits: 2,
            maximumFractionDigits: 2,
          });
          const pct = Math.round(100 / splitDesignations.length);
          const breakdown = splitDesignations
            .map((area) => escapeHtml(area) + ': ' + safeCurrency + ' ' + escapeHtml(share) + ' (' + pct + '%)')
            .join('<br/>');
          return '<tr><td style="padding: 10px; border: 1px solid #e2e8f0; background: #f7fafc;"><strong>Split Allocation</strong></td><td style="padding: 10px; border: 1px solid #e2e8f0;">' + breakdown + '</td></tr>';
        })()
      : '';
  const conversionNote =
    meta.converted_to_ngn && meta.original_currency && meta.original_amount
      ? '<br/><span style="font-size:12px;color:#4a5568;">(Converted from ' +
        escapeHtml(meta.original_currency) +
        ' ' +
        escapeHtml(Number(meta.original_amount).toFixed(2)) +
        (meta.exchange_rate ? ' @ ₦' + escapeHtml(Number(meta.exchange_rate).toFixed(2)) + '/$' : '') +
        ')</span>'
      : '';

  const receiptHtml = '<!DOCTYPE html><html><head><meta charset="utf-8"><title>' + receiptTitle + '</title></head><body style="font-family: Georgia, serif; max-width: 600px; margin: 0 auto; padding: 20px; color: #1a202c;">' + testBanner + '<div style="text-align: center; border-bottom: 3px solid ' + (isTestPayment ? '#c53030' : '#1a365d') + '; padding-bottom: 20px; margin-bottom: 20px;"><img src="' + ALIVE_LOGO_URL + '" alt="ALIVE Nigeria" width="88" height="88" style="display:block;margin:0 auto 12px;border:0;outline:none;" /><h1 style="color: #1a365d; margin: 0;">ALIVE Nigeria</h1>' + receiptSubtitle + '</div><div style="padding: 10px 0;"><p>Dear ' + safeDonorName + ',</p><p>' + introLine + '</p><table style="width: 100%; border-collapse: collapse; margin: 20px 0;">' + modeRow + '<tr><td style="padding: 10px; border: 1px solid #e2e8f0; background: #f7fafc;"><strong>Donor Name</strong></td><td style="padding: 10px; border: 1px solid #e2e8f0;">' + safeDonorName + '</td></tr><tr><td style="padding: 10px; border: 1px solid #e2e8f0; background: #f7fafc;"><strong>Purpose</strong></td><td style="padding: 10px; border: 1px solid #e2e8f0;">' + safeProjectName + '</td></tr>' + splitRow + '<tr><td style="padding: 10px; border: 1px solid #e2e8f0; background: #f7fafc;"><strong>Amount</strong></td><td style="padding: 10px; border: 1px solid #e2e8f0;">' + safeCurrency + ' ' + safeAmount + conversionNote + '</td></tr><tr><td style="padding: 10px; border: 1px solid #e2e8f0; background: #f7fafc;"><strong>Reference</strong></td><td style="padding: 10px; border: 1px solid #e2e8f0;">' + safeReference + '</td></tr><tr><td style="padding: 10px; border: 1px solid #e2e8f0; background: #f7fafc;"><strong>Date</strong></td><td style="padding: 10px; border: 1px solid #e2e8f0;">' + safeDate + '</td></tr><tr><td style="padding: 10px; border: 1px solid #e2e8f0; background: #f7fafc;"><strong>Payment Method</strong></td><td style="padding: 10px; border: 1px solid #e2e8f0;">' + safePaymentMethod + '</td></tr><tr><td style="padding: 10px; border: 1px solid #e2e8f0; background: #f7fafc;"><strong>Project</strong></td><td style="padding: 10px; border: 1px solid #e2e8f0;">' + safeProjectName + '</td></tr></table><p style="color: #4a5568; font-size: 14px;">' + footerCopy + '</p></div><div style="text-align: center; border-top: 1px solid #e2e8f0; padding-top: 20px; color: #999; font-size: 12px;"><p>ALIVE Nigeria &mdash; ' + (isTestPayment ? 'Test Mode Receipt' : 'Thank you for your generosity.') + '</p></div></body></html>';

  try {
    if (process.env.RESEND_API_KEY) {
      // Receipts always come from the dedicated receipts@ identity.
      // Test receipts are NOT cc'd to the live finance inbox.
      const sender =
        process.env.RECEIPT_SENDER_EMAIL || 'ALIVE Nigeria App <receipts@app.alivenigeria.org>';
      const replyTo = process.env.REPLY_TO_EMAIL || 'app@alivenigeria.org';
      const emailPayload = {
        from: sender,
        to: [email],
        reply_to: replyTo,
        subject: isTestPayment
          ? '[TEST] ALIVE Nigeria Donation Receipt (No Real Charge) - ' + reference
          : 'Your ALIVE Nigeria Donation Receipt - ' + reference,
        html: receiptHtml
      };
      if (!isTestPayment) {
        emailPayload.cc = [replyTo];
      }
      const emailRes = await fetch('https://api.resend.com/emails', {
        method: 'POST',
        headers: {
          'Authorization': 'Bearer ' + process.env.RESEND_API_KEY,
          'Content-Type': 'application/json'
        },
        body: JSON.stringify(emailPayload)
      });
      const resText = await emailRes.text();
      if (!emailRes.ok) {
        console.error('Resend receipt FAILED ->', emailRes.status, resText);
        return false;
      }
      return true;
    } else {
      console.log('Receipt generated (no email service configured):', reference);
      return false;
    }
  } catch (err) {
    console.error('Failed to send receipt:', err);
    return false;
  }
}
// imports moved to top of file

const databaseId = process.env.APPWRITE_DATABASE_ID || '6a089307002e54291a32';
const donationsCollectionId = process.env.APPWRITE_DONATION_RECORDS_COLLECTION_ID || 'donation_records';
const projectsCollectionId = process.env.APPWRITE_PROJECTS_COLLECTION_ID || 'projects';
const paymentLogsCollectionId = process.env.APPWRITE_PAYMENT_LOGS_COLLECTION_ID || 'payment_logs';

export default async ({ req, res, log, error }) => {
  if (req.method !== 'POST') {
    return res.text('Method Not Allowed', 405);
  }

  try {
    const candidateSecrets = [
      process.env.PAYSTACK_SECRET_KEY,
      process.env.PAYSTACK_LIVE_SECRET_KEY,
      process.env.PAYSTACK_TEST_SECRET_KEY,
    ].filter((s) => typeof s === 'string' && s.trim());

    if (candidateSecrets.length === 0) {
      error('Missing PAYSTACK_SECRET_KEY in environment.');
      return res.text('Paystack is not configured.', 500);
    }

    const rawBody =
      typeof req.bodyRaw === 'string'
        ? req.bodyRaw
        : typeof req.bodyText === 'string'
          ? req.bodyText
          : typeof req.body === 'string'
            ? req.body
            : JSON.stringify(req.body || {});
    const signature = req.headers['x-paystack-signature'];

    let matchedSecret = null;
    for (const sec of candidateSecrets) {
      const computed = crypto.createHmac('sha512', sec).update(rawBody).digest('hex');
      if (isValidSignature(signature, computed)) {
        matchedSecret = sec;
        break;
      }
    }

    if (!matchedSecret) {
      return res.text('Invalid signature', 401);
    }

    const event = typeof req.body === 'string' ? JSON.parse(req.body || '{}') : req.body || {};
    const type = event?.event;
    const data = event?.data || {};
    const reference = data.reference;
    if (!reference) {
      return res.text('Missing reference', 400);
    }

    const databases = appwriteDatabases(req);

    // Isolate ALIVE Nigeria App transactions from the shared Membership Portal
    // on the same Paystack account. Any Paystack event without app metadata,
    // app reference prefix, or a pre-created donation_records row is ignored.
    const metaRaw =
      typeof data.metadata === 'string'
        ? (() => { try { return JSON.parse(data.metadata); } catch (_) { return {}; } })()
        : (data.metadata || {});

    const refUpper = String(reference || '').toUpperCase();

    // Forward standalone ALIVE Meet subscription events cleanly without touching ministry donations
    if (
      metaRaw.product === 'alive_meet' ||
      metaRaw.app_id === 'alive_meet' ||
      refUpper.startsWith('MEET-') ||
      refUpper.startsWith('MEET_')
    ) {
      const meetWebhookUrl = (
        process.env.ALIVE_MEET_WEBHOOK_URL ||
        'https://meet.alivenigeria.org/api/meet/paystack-webhook'
      ).trim();
      try {
        const fwdRes = await fetch(meetWebhookUrl, {
          method: 'POST',
          headers: {
            'Content-Type': 'application/json',
            'x-paystack-signature': String(signature || ''),
          },
          body: rawBody,
          signal: AbortSignal.timeout(6000),
        });
        log(`Forwarded ALIVE Meet Paystack webhook (${type}) for ${reference} -> ${fwdRes.status}`);
        return res.json({ ok: true, forwarded: 'alive_meet', status: fwdRes.status });
      } catch (fwdErr) {
        error(`ALIVE Meet webhook forward error for ${reference}: ${fwdErr.message}`);
        return res.json({ ok: false, forwarded: 'alive_meet', error: fwdErr.message }, 502);
      }
    }

    // Forward standalone Disciple Path partnership & team-seat events cleanly without touching ministry donations
    if (
      metaRaw.app === 'disciple_path' ||
      metaRaw.app_id === 'disciple_path' ||
      refUpper.startsWith('DP_PART_') ||
      refUpper.startsWith('DP-')
    ) {
      const dpWebhookUrl = (
        process.env.DISCIPLE_PATH_WEBHOOK_URL ||
        'https://dp-api.alivenigeria.org/v1/partnerships/paystack/webhook'
      ).trim();
      try {
        const fwdRes = await fetch(dpWebhookUrl, {
          method: 'POST',
          headers: {
            'Content-Type': 'application/json',
            'x-paystack-signature': String(signature || ''),
          },
          body: rawBody,
          signal: AbortSignal.timeout(6000),
        });
        log(`Forwarded Disciple Path Paystack webhook (${type}) for ${reference} -> ${fwdRes.status}`);
        return res.json({ ok: true, forwarded: 'disciple_path', status: fwdRes.status });
      } catch (fwdErr) {
        error(`Disciple Path webhook forward error for ${reference}: ${fwdErr.message}`);
        return res.json({ ok: false, forwarded: 'disciple_path', error: fwdErr.message }, 502);
      }
    }

    const planName = String(data.plan?.name || data.plan_object?.name || '').trim();
    let isAppTx =
      metaRaw.app_id === 'alive_nigeria_app' ||
      metaRaw.app_id === 'wonder_junction' ||
      metaRaw.app_id === 'keepers_of_the_kingdom' ||
      metaRaw.source === 'alive_ng_app' ||
      metaRaw.source === 'wonder_junction_app' ||
      metaRaw.source === 'keepers_app' ||
      metaRaw.source === 'web_donation_page' ||
      Boolean(metaRaw.donation_id) ||
      String(reference).startsWith('ALIVE') ||
      String(reference).startsWith('don_') ||
      refUpper.startsWith('WJ-') ||
      refUpper.startsWith('WJ_') ||
      refUpper.startsWith('KOTK-') ||
      refUpper.startsWith('KOTK_') ||
      planName.startsWith('ALIVE Monthly');

    if (!isAppTx) {
      try {
        await databases.getDocument(databaseId, donationsCollectionId, reference);
        isAppTx = true;
      } catch (_) { }
    }

    if (!isAppTx) {
      log(`Ignoring non-app Paystack webhook (${type}) for ${reference}`);
      return res.json({ ok: true, ignored: true, reason: 'non_app_transaction' });
    }

    await writePaymentLog(databases, type, reference, 'received', event);

    const isTestTx = (data.domain || (matchedSecret.startsWith('sk_test_') ? 'test' : 'live')) === 'test';
    const metadata = {
      ...metaRaw,
      processor: 'paystack',
      domain: isTestTx ? 'test' : 'live',
      is_test: isTestTx,
      mode: isTestTx ? 'test' : 'live',
      authoritative_amount_major: Number(data.amount || 0) / 100,
      channel: data.channel,
      fees: data.fees,
      gateway_response: data.gateway_response,
      paid_at: data.paid_at,
    };

    if (type === 'charge.success') {
      // Preserve any client-stored metadata (such as split fund_designations)
      // when Paystack's webhook payload does not include all fields.
      let mergedMetadata = { ...metadata };
      try {
        const existingDoc = await databases.getDocument(databaseId, donationsCollectionId, reference);
        if (existingDoc && existingDoc.metadata) {
          const parsedExisting = typeof existingDoc.metadata === 'string'
            ? JSON.parse(existingDoc.metadata)
            : existingDoc.metadata;
          if (parsedExisting && typeof parsedExisting === 'object') {
            mergedMetadata = { ...parsedExisting, ...metadata };
          }
        }
      } catch (_) { }

      // Store the same purpose string the receipt shows, so the donation
      // record, the receipt and the admin export all agree.
      const purpose = resolvePurposeFromMetadata(mergedMetadata);
      const settledAmountKobo = Number(data.amount || 0);
      const settledAmountMajor = Number.isFinite(settledAmountKobo) && settledAmountKobo > 0 ? settledAmountKobo / 100 : undefined;
      const settledCurrency = String(data.currency || '').trim().toUpperCase() || undefined;
      const resolvedDonorName =
        String(mergedMetadata.donor_name || '').trim() ||
        [data.customer?.first_name, data.customer?.last_name].filter(Boolean).join(' ').trim() ||
        String(data.customer?.email || '').trim() ||
        'Donor';
      await updateDonation(databases, reference, {
        status: 'completed',
        transaction_id: data.id?.toString(),
        ...(settledAmountMajor !== undefined ? { amount: settledAmountMajor, amount_kobo: Math.round(settledAmountKobo) } : {}),
        ...(settledCurrency ? { currency: settledCurrency } : {}),
        user_name: resolvedDonorName,
        purpose,
        project_title: purpose,
        is_test: isTestTx,
        completed_at: data.paid_at || new Date().toISOString(),
        updated_at: new Date().toISOString(),
        metadata: JSON.stringify(mergedMetadata),
      }, data);
      // The reference and settled currency are what make the credit
      // idempotent -- the same charge can reach us from Paystack more than
      // once, and the donor's own verify call increments too.
      await incrementProjectRaised(databases, mergedMetadata, log, reference, data?.currency);
      // Guarded so the donor's own verify call cannot send a second copy.
      if (await hasReceiptBeenSent(databases, reference)) {
        log(`Receipt already sent for ${reference}; not resending`);
      } else {
        const sent = await sendDonationReceipt({ ...data, metadata: mergedMetadata });
        if (sent) {
          await markReceiptSent(databases, reference);
        }
      }
    } else if (type === 'charge.failed' || type === 'charge.abandoned') {
      await updateDonation(databases, reference, {
        status: 'failed',
        updated_at: new Date().toISOString(),
        metadata: JSON.stringify(metadata),
      }, data);
    } else {
      await updateDonation(databases, reference, {
        updated_at: new Date().toISOString(),
        metadata: JSON.stringify(metadata),
      }, data);
    }

    return res.text('OK');
  } catch (err) {
    error(`Paystack webhook failed: ${err.message}`);
    return res.text('Internal Server Error', 500);
  }
};

function isValidSignature(received, expected) {
  if (typeof received !== 'string' || !received) return false;

  const receivedBuffer = Buffer.from(received, 'hex');
  const expectedBuffer = Buffer.from(expected, 'hex');
  if (receivedBuffer.length !== expectedBuffer.length) return false;

  return crypto.timingSafeEqual(receivedBuffer, expectedBuffer);
}

function appwriteDatabases(req) {
  const apiKey =
    process.env.APPWRITE_FUNCTION_API_KEY ||
    process.env.APPWRITE_API_KEY ||
    req?.headers?.['x-appwrite-key'];
  const endpoint = process.env.APPWRITE_FUNCTION_API_ENDPOINT || process.env.APPWRITE_ENDPOINT;
  const projectId = process.env.APPWRITE_FUNCTION_PROJECT_ID || process.env.APPWRITE_PROJECT_ID;
  if (!apiKey || !endpoint || !projectId) {
    throw new Error('Missing Appwrite function API credentials.');
  }
  const client = new Client().setEndpoint(endpoint).setProject(projectId).setKey(apiKey);
  return new Databases(client);
}

async function updateDonation(databases, reference, data, paystackData) {
  const tryWrite = async (payload) => {
    try {
      await databases.updateDocument(databaseId, donationsCollectionId, reference, payload);
    } catch (err) {
      if (err?.code && err.code !== 404) throw err;
      const amountKobo = Number(paystackData?.amount || 0);
      const customerEmail = paystackData?.customer?.email || paystackData?.metadata?.email || '';
      const donorName =
        payload.user_name ||
        String(paystackData?.metadata?.donor_name || '').trim() ||
        [paystackData?.customer?.first_name, paystackData?.customer?.last_name].filter(Boolean).join(' ').trim() ||
        customerEmail ||
        'Donor';
      await databases.createDocument(databaseId, donationsCollectionId, reference, {
        reference,
        status: 'pending',
        ...payload,
        processor: 'paystack',
        amount_kobo: Number.isFinite(amountKobo) && amountKobo > 0 ? Math.round(amountKobo) : 1,
        amount: Number.isFinite(amountKobo) && amountKobo > 0 ? amountKobo / 100 : 0,
        currency: paystackData?.currency || 'NGN',
        user_id: paystackData?.metadata?.user_id || paystackData?.metadata?.appwrite_user_id || 'paystack-webhook',
        user_name: donorName,
        user_email: customerEmail,
        email: customerEmail,
        type: paystackData?.metadata?.donation_type || 'generalSupport',
        payment_method: 'paystack',
        created_at: paystackData?.paid_at || new Date().toISOString(),
      });
    }
  };
  try {
    await tryWrite(data);
  } catch (err) {
    if (String(err?.message || '').includes('is_test')) {
      const { is_test: _ignored, ...withoutTest } = data;
      await tryWrite(withoutTest);
    } else {
      throw err;
    }
  }
}

// The credit marker lives on the donation row so the same payment cannot be
// counted twice, no matter which of the two independent handlers sees it
// first. `paystackPayments` writes the same field, and both functions read it.
const PROJECT_CREDIT_FIELD = 'project_credited_at';

// Giving toward these does not raise a project target.
const NON_PROJECT_IDS = new Set(['general_mission_fund', 'general_support', '']);

async function hasProjectCredit(databases, reference) {
  if (!databases || !donationsCollectionId || !reference) return false;
  try {
    const donation = await databases.getDocument(databaseId, donationsCollectionId, reference);
    return Boolean(donation && donation[PROJECT_CREDIT_FIELD]);
  } catch (_) {
    // No row yet means not yet credited -- never drop a real payment.
    return false;
  }
}

async function markProjectCredited(databases, reference) {
  if (!databases || !donationsCollectionId || !reference) return;
  try {
    await databases.updateDocument(databaseId, donationsCollectionId, reference, {
      [PROJECT_CREDIT_FIELD]: new Date().toISOString(),
    });
  } catch (_) {
    // The total is already correct; not worth failing the webhook over.
  }
}

// The donor's `verify_transaction` call also sends a receipt, so this used to
// deliver two identical "Official Donation Receipt" emails for one gift. The
// marker lives on the donation row and is shared with `paystackPayments`.
const RECEIPT_SENT_FIELD = 'receipt_sent_at';

async function hasReceiptBeenSent(databases, reference) {
  if (!databases || !donationsCollectionId || !reference) return false;
  try {
    const donation = await databases.getDocument(databaseId, donationsCollectionId, reference);
    return Boolean(donation && donation[RECEIPT_SENT_FIELD]);
  } catch (_) {
    return false;
  }
}

async function markReceiptSent(databases, reference) {
  if (!databases || !donationsCollectionId || !reference) return;
  try {
    await databases.updateDocument(databaseId, donationsCollectionId, reference, {
      [RECEIPT_SENT_FIELD]: new Date().toISOString(),
    });
  } catch (_) {
    // The mail is already out; a missing stamp only risks a duplicate.
  }
}

/**
 * Adds to a project's raised total.
 *
 * `??` rather than `||` matters: a new project has `raised === 0`, and `||`
 * reads that as "unset" and falls through to `amount_raised`.
 */
async function addToProjectRaised({ databases, projectId, amount }) {
  const project = await databases.getDocument(databaseId, projectsCollectionId, projectId);
  const current = Number(project.raised ?? project.amount_raised ?? 0);
  const next = current + amount;
  await databases.updateDocument(databaseId, projectsCollectionId, projectId, {
    raised: next,
    amount_raised: next,
    updated_at: new Date().toISOString(),
  });
  return next;
}

/**
 * Credits a project's raised counter, at most once per payment reference.
 *
 * Paystack can deliver the same transaction more than once, and the donor's
 * `verify_transaction` call also touches the same counter. The guard is on
 * the stored reference, not on this run, so a retry is a no-op.
 */
async function incrementProjectRaised(databases, metadata, log, reference, currency) {
  const rawProjectIds = [];
  const metaProjectIds = metadata.project_ids;
  if (Array.isArray(metaProjectIds)) {
    for (const id of metaProjectIds) {
      const clean = String(id || '').trim();
      if (clean && !NON_PROJECT_IDS.has(clean)) rawProjectIds.push(clean);
    }
  } else if (typeof metaProjectIds === 'string' && metaProjectIds.trim()) {
    try {
      const parsed = JSON.parse(metaProjectIds);
      if (Array.isArray(parsed)) {
        for (const id of parsed) {
          const clean = String(id || '').trim();
          if (clean && !NON_PROJECT_IDS.has(clean)) rawProjectIds.push(clean);
        }
      }
    } catch {
      for (const id of metaProjectIds.split(',')) {
        const clean = String(id || '').trim();
        if (clean && !NON_PROJECT_IDS.has(clean)) rawProjectIds.push(clean);
      }
    }
  }
  const singleProjectId = String(metadata.project_id || '').trim();
  if (singleProjectId && !NON_PROJECT_IDS.has(singleProjectId)) {
    rawProjectIds.push(singleProjectId);
  }
  const targetProjectIds = [...new Set(rawProjectIds)];

  const authoritativeAmount = Number(metadata.authoritative_amount_major || 0);
  const amount = authoritativeAmount > 0
    ? authoritativeAmount
    : Number(metadata.amount_ngn || metadata.amount || 0);
  if (targetProjectIds.length === 0 || !Number.isFinite(amount) || amount <= 0) return;

  const isTestMode = metadata.domain
    ? metadata.domain === 'test'
    : (process.env.PAYSTACK_SECRET_KEY || '').startsWith('sk_test_');
  if (isTestMode) {
    log(`[TEST GUARD] Test payment detected - skipping project credit for ${targetProjectIds.join(', ')}`);
    return;
  }

  try {
    if (await hasProjectCredit(databases, reference)) {
      log(`Project(s) ${targetProjectIds.join(', ')} already credited for ${reference}; not double counting`);
      return;
    }

    const settled = String(currency || 'NGN').toUpperCase();
    let totalNgnCredit = amount;
    if (settled === 'USD') {
      const rawRate = Number(metadata.exchange_rate_usd_ngn ?? metadata.exchange_rate);
      let rate = Number.isFinite(rawRate) && rawRate >= 500 && rawRate <= 5000 ? rawRate : null;
      if (!rate) {
        // Resolve live USD->NGN rate when not supplied in metadata (e.g. recurring USD renewals)
        try {
          const fxRes = await fetch('https://open.er-api.com/v6/latest/USD', {
            signal: AbortSignal.timeout(5000),
          });
          if (fxRes.ok) {
            const fxJson = await fxRes.json();
            const liveRate = Number(fxJson?.rates?.NGN);
            if (Number.isFinite(liveRate) && liveRate >= 500 && liveRate <= 5000) {
              rate = liveRate;
            }
          }
        } catch (_) {}
      }
      rate = rate || Number(process.env.USD_TO_NGN_RATE || 1380);
      totalNgnCredit = Math.round(amount * rate);
      log(`Converting USD donation ($${amount}) to ₦${totalNgnCredit} NGN at rate ${rate} for ${targetProjectIds.join(', ')}`);
    }
    const designationsList = Array.isArray(metadata.fund_designations)
      ? metadata.fund_designations.filter(Boolean)
      : [];
    const metaSplitCount = Number(metadata.split_count || 0);
    const effectiveSplitCount = Math.max(
      Number.isFinite(metaSplitCount) ? metaSplitCount : 0,
      designationsList.length,
      targetProjectIds.length,
      1,
    );
    const creditShare = effectiveSplitCount > 1
      ? Math.round(totalNgnCredit / effectiveSplitCount)
      : totalNgnCredit;
    if (effectiveSplitCount > 1) {
      log(`Split donation (${effectiveSplitCount} areas): crediting proportional share ₦${creditShare} to each of [${targetProjectIds.join(', ')}]`);
    }

    let creditedCount = 0;
    for (const projectId of targetProjectIds) {
      try {
        const raised = await addToProjectRaised({ databases, projectId, amount: creditShare });
        creditedCount++;
        log(`Credited project ${projectId} to ${raised}`);
      } catch (singleErr) {
        log(`Skipping project ${projectId} raised update: ${singleErr.message}`);
      }
    }
    if (creditedCount > 0) {
      await markProjectCredited(databases, reference);
    }
  } catch (err) {
    log(`Skipping project raised update: ${err.message}`);
  }
}

async function writePaymentLog(databases, event, reference, status, payload) {
  await databases.createDocument(
    databaseId,
    paymentLogsCollectionId,
    ID.unique(),
    {
      provider: 'paystack',
      reference,
      event,
      status,
      payload: JSON.stringify(payload),
      created_at: new Date().toISOString(),
    },
  );
}
