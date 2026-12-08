import crypto from 'node:crypto';

const DEFAULT_ENDPOINT = 'https://api.alivenigeria.org/v1';
const DEFAULT_SENDER = 'ALIVE Nigeria App <msg@app.alivenigeria.org>';
const DEFAULT_REPLY_TO = 'app@alivenigeria.org';
const DEFAULT_WEB_URL = 'https://app.alivenigeria.org';
const ALIVE_PNG_LOGO_URL = 'https://app.alivenigeria.org/icons/Icon-192.png';

const VERIFY_TTL_MS = 2 * 60 * 60 * 1000; // 2 hours
const RECOVERY_TTL_MS = 60 * 60 * 1000; // 1 hour
const SEND_COOLDOWN_MS = 30 * 1000; // 30 seconds

function escapeHtml(value) {
  return String(value ?? '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

function getAppwriteConfig() {
  const rawEp = (
    process.env.APPWRITE_ENDPOINT ||
    process.env.APPWRITE_FUNCTION_API_ENDPOINT ||
    DEFAULT_ENDPOINT
  )
    .trim()
    .replace(/\/+$/, '');
  const endpoint = rawEp.endsWith('/v1') ? rawEp : `${rawEp}/v1`;
  const projectId = (
    process.env.APPWRITE_PROJECT_ID ||
    process.env.APPWRITE_FUNCTION_PROJECT_ID ||
    '6a3bef53002f5090dedf'
  ).trim();
  const apiKey = (
    process.env.APPWRITE_API_KEY ||
    process.env.APPWRITE_FUNCTION_API_KEY ||
    ''
  ).trim();
  return { endpoint, projectId, apiKey };
}

function parseBody(req) {
  if (req.body !== null && typeof req.body === 'object') {
    return req.body;
  }
  const raw =
    typeof req.bodyRaw === 'string'
      ? req.bodyRaw
      : typeof req.body === 'string'
        ? req.body
        : '{}';
  try {
    return JSON.parse(raw || '{}');
  } catch {
    return {};
  }
}

function deriveSigningKey(apiKey) {
  return crypto
    .createHmac('sha256', apiKey)
    .update('alive-auth-mail-token-v1')
    .digest();
}

function sha256Hex(value) {
  return crypto.createHash('sha256').update(String(value)).digest('hex');
}

function signToken(prefix, payloadObj, signingKey) {
  const payloadB64 = Buffer.from(JSON.stringify(payloadObj), 'utf8').toString('base64url');
  const sigB64 = crypto
    .createHmac('sha256', signingKey)
    .update(`${prefix}.${payloadB64}`)
    .digest('base64url');
  return `${prefix}.${payloadB64}.${sigB64}`;
}

function verifyToken(token, expectedPrefix, signingKey) {
  const parts = String(token || '').trim().split('.');
  if (parts.length !== 3 || parts[0] !== expectedPrefix) return null;
  const [prefix, payloadB64, sigB64] = parts;
  const expectedSig = crypto
    .createHmac('sha256', signingKey)
    .update(`${prefix}.${payloadB64}`)
    .digest('base64url');
  const a = Buffer.from(sigB64, 'utf8');
  const b = Buffer.from(expectedSig, 'utf8');
  if (a.length !== b.length || !crypto.timingSafeEqual(a, b)) {
    return null;
  }
  try {
    const decoded = JSON.parse(Buffer.from(payloadB64, 'base64url').toString('utf8'));
    if (!decoded || typeof decoded !== 'object') return null;
    if (typeof decoded.exp !== 'number' || Date.now() > decoded.exp) return null;
    return decoded;
  } catch {
    return null;
  }
}

async function appwriteAdminFetch(cfg, path, options = {}) {
  const res = await fetch(`${cfg.endpoint}${path}`, {
    ...options,
    headers: {
      'X-Appwrite-Project': cfg.projectId,
      'X-Appwrite-Key': cfg.apiKey,
      'Content-Type': 'application/json',
      ...(options.headers || {}),
    },
    signal: options.signal || AbortSignal.timeout(10000),
  });
  return res;
}

async function sendResendEmail({ to, subject, html }) {
  const apiKey = (process.env.RESEND_API_KEY || '').trim();
  if (!apiKey) {
    throw new Error('RESEND_API_KEY is not configured');
  }
  const from = (process.env.SENDER_EMAIL || DEFAULT_SENDER).trim();
  const replyTo = (process.env.REPLY_TO_EMAIL || DEFAULT_REPLY_TO).trim();
  const res = await fetch('https://api.resend.com/emails', {
    method: 'POST',
    headers: {
      Authorization: `Bearer ${apiKey}`,
      'Content-Type': 'application/json',
    },
    body: JSON.stringify({
      from,
      to: [to],
      reply_to: replyTo,
      subject,
      html,
    }),
    signal: AbortSignal.timeout(12000),
  });
  if (!res.ok) {
    const detail = await res.text().catch(() => '');
    throw new Error(`Resend failed (${res.status}): ${detail.slice(0, 200)}`);
  }
}

function buildBrandedEmailHtml({
  title,
  greetingName,
  introParagraph,
  detailParagraph,
  ctaLabel,
  ctaUrl,
  expiryNote,
  securityNote,
}) {
  const safeTitle = escapeHtml(title);
  const safeName = escapeHtml(greetingName || 'Friend');
  const safeCtaUrl = escapeHtml(ctaUrl);
  const support = process.env.REPLY_TO_EMAIL || DEFAULT_REPLY_TO;
  const safeSupport = escapeHtml(support);

  return `<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>${safeTitle} — ALIVE Nigeria App</title>
</head>
<body style="margin:0;padding:0;background-color:#F5F3EE;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,Helvetica,Arial,sans-serif;color:#17263B;">
  <table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="background-color:#F5F3EE;padding:28px 12px;">
    <tr>
      <td align="center">
        <table role="presentation" width="600" cellspacing="0" cellpadding="0" border="0" style="width:100%;max-width:600px;background-color:#FFFFFF;border-radius:16px;border:1px solid #E7E0D1;overflow:hidden;box-shadow:0 6px 24px rgba(15,23,42,0.06);">
          <tr>
            <td style="background-color:#233E5F;padding:30px 28px;text-align:center;">
              <img src="${ALIVE_PNG_LOGO_URL}" alt="ALIVE Nigeria App" width="64" height="64" style="display:block;margin:0 auto 12px;width:64px;height:64px;border-radius:14px;border:0;" />
              <div style="color:#E5B94D;font-size:22px;font-weight:800;letter-spacing:0.3px;">ALIVE Nigeria App</div>
              <div style="margin-top:4px;color:#E2E8F0;font-size:13px;">Adventist Laymen&rsquo;s Services &amp; Industries &bull; Nigeria</div>
            </td>
          </tr>
          <tr>
            <td style="padding:32px 28px 24px;">
              <h1 style="margin:0 0 14px;color:#17263B;font-size:21px;font-weight:700;line-height:1.3;">${safeTitle}</h1>
              <p style="margin:0 0 14px;color:#334155;font-size:15px;line-height:1.65;">Hello ${safeName},</p>
              <p style="margin:0 0 14px;color:#334155;font-size:15px;line-height:1.65;">${introParagraph}</p>
              <p style="margin:0 0 24px;color:#475569;font-size:15px;line-height:1.65;">${detailParagraph}</p>
              <table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="margin:24px 0;">
                <tr>
                  <td align="center">
                    <a href="${safeCtaUrl}" style="display:inline-block;background-color:#233E5F;color:#FFFFFF;text-decoration:none;padding:14px 32px;border-radius:10px;font-size:15px;font-weight:700;letter-spacing:0.2px;">${escapeHtml(ctaLabel)}</a>
                  </td>
                </tr>
              </table>
              <p style="margin:0 0 18px;color:#64748B;font-size:13px;line-height:1.55;">${escapeHtml(expiryNote)}</p>
              <div style="background-color:#F8FAFC;border:1px solid #E2E8F0;border-radius:10px;padding:14px 16px;margin-bottom:18px;">
                <div style="color:#475569;font-size:12px;font-weight:600;margin-bottom:6px;">If the button above does not open, copy and paste this link into your browser:</div>
                <div style="color:#233E5F;font-size:12px;line-height:1.5;word-break:break-all;">${safeCtaUrl}</div>
              </div>
              <p style="margin:0;color:#64748B;font-size:13px;line-height:1.55;">${securityNote} For assistance, reach us at <a href="mailto:${safeSupport}" style="color:#233E5F;font-weight:600;">${safeSupport}</a>.</p>
            </td>
          </tr>
          <tr>
            <td style="background-color:#F8FAFC;border-top:1px solid #E2E8F0;padding:18px 28px;text-align:center;">
              <p style="margin:0;color:#64748B;font-size:12px;line-height:1.5;">&copy; ${new Date().getFullYear()} ALIVE Nigeria App. All rights reserved.</p>
            </td>
          </tr>
        </table>
      </td>
    </tr>
  </table>
</body>
</html>`;
}

export async function handleSendVerification({ req, res, log, error }) {
  try {
    const callerUserId = String(req.headers['x-appwrite-user-id'] || '').trim();
    if (!callerUserId) {
      return res.json({ error: 'Authentication required.' }, 401);
    }

    const cfg = getAppwriteConfig();
    if (!cfg.apiKey) {
      return res.json({ error: 'Server auth key not configured.' }, 500);
    }

    const userRes = await appwriteAdminFetch(cfg, `/users/${encodeURIComponent(callerUserId)}`);
    if (!userRes.ok) {
      return res.json({ error: 'User account not found.' }, 404);
    }
    const user = await userRes.json();
    if (user.emailVerification === true) {
      return res.json({ ok: true, alreadyVerified: true });
    }

    const email = String(user.email || '').trim().toLowerCase();
    if (!email) {
      return res.json({ error: 'Account has no email address.' }, 400);
    }

    const prefs = user.prefs && typeof user.prefs === 'object' ? { ...user.prefs } : {};
    const lastSentAt = Number(prefs.alive_ver_sent_at || 0);
    if (lastSentAt > 0 && Date.now() - lastSentAt < SEND_COOLDOWN_MS) {
      return res.json({ ok: true, cooldown: true });
    }

    const nonce = crypto.randomBytes(24).toString('hex');
    const exp = Date.now() + VERIFY_TTL_MS;
    const token = signToken(
      'av1',
      { kind: 'ver', uid: user.$id, email, exp, n: nonce },
      deriveSigningKey(cfg.apiKey),
    );

    const updatedPrefs = {
      ...prefs,
      alive_ver_nonce: sha256Hex(nonce),
      alive_ver_exp: String(exp),
      alive_ver_sent_at: String(Date.now()),
    };
    const prefRes = await appwriteAdminFetch(
      cfg,
      `/users/${encodeURIComponent(user.$id)}/prefs`,
      { method: 'PATCH', body: JSON.stringify({ prefs: updatedPrefs }) },
    );
    if (!prefRes.ok) {
      const msg = await prefRes.text().catch(() => '');
      throw new Error(`Failed to persist verification state (${prefRes.status}): ${msg}`);
    }

    const webBase = (process.env.APP_WEB_URL || DEFAULT_WEB_URL).replace(/\/+$/, '');
    const verifyUrl =
      `${webBase}/verify-email?userId=${encodeURIComponent(user.$id)}&secret=${encodeURIComponent(token)}`;
    const html = buildBrandedEmailHtml({
      title: 'Verify Your Email Address',
      greetingName: user.name || email.split('@')[0],
      introParagraph:
        'Thank you for joining the <strong>ALIVE Nigeria App</strong> community. Please confirm your email address so your account stays secure and receives important fellowship updates.',
      detailParagraph: 'Tap the button below to verify your email address in one click:',
      ctaLabel: 'Verify My Email',
      ctaUrl: verifyUrl,
      expiryNote: 'This verification link expires in 2 hours and can only be used once.',
      securityNote: 'If you did not create an ALIVE Nigeria App account, you may ignore this message.',
    });

    await sendResendEmail({
      to: email,
      subject: 'Verify your ALIVE Nigeria App email address',
      html,
    });

    log(`Branded verification email sent to user ${user.$id}`);
    return res.json({ ok: true });
  } catch (err) {
    error(`handleSendVerification error: ${err?.message || err}`);
    return res.json({ error: 'Unable to send verification email right now.' }, 500);
  }
}

export async function handleConfirmVerification({ req, res, log, error }) {
  try {
    const body = parseBody(req);
    const userId = String(body.userId || '').trim();
    const secret = String(body.secret || '').trim();
    if (!userId || !secret) {
      return res.json({ error: 'Invalid verification link parameters.' }, 400);
    }

    const cfg = getAppwriteConfig();
    if (!cfg.apiKey) {
      return res.json({ error: 'Server auth key not configured.' }, 500);
    }

    const payload = verifyToken(secret, 'av1', deriveSigningKey(cfg.apiKey));
    if (!payload || payload.kind !== 'ver' || payload.uid !== userId) {
      return res.json({ error: 'Invalid or expired verification token.' }, 401);
    }

    const userRes = await appwriteAdminFetch(cfg, `/users/${encodeURIComponent(userId)}`);
    if (!userRes.ok) {
      return res.json({ error: 'Invalid or expired verification token.' }, 401);
    }
    const user = await userRes.json();
    const prefs = user.prefs && typeof user.prefs === 'object' ? { ...user.prefs } : {};
    const storedHash = String(prefs.alive_ver_nonce || '');
    const suppliedHash = sha256Hex(payload.n || '');
    const storedEmail = String(user.email || '').trim().toLowerCase();

    if (
      !storedHash ||
      storedEmail !== String(payload.email || '').trim().toLowerCase() ||
      storedHash.length !== suppliedHash.length ||
      !crypto.timingSafeEqual(Buffer.from(storedHash), Buffer.from(suppliedHash))
    ) {
      return res.json({ error: 'This verification link has already been used or expired.' }, 401);
    }

    const verRes = await appwriteAdminFetch(
      cfg,
      `/users/${encodeURIComponent(userId)}/verification`,
      { method: 'PATCH', body: JSON.stringify({ emailVerification: true }) },
    );
    if (!verRes.ok) {
      const detail = await verRes.text().catch(() => '');
      throw new Error(`Verification update failed (${verRes.status}): ${detail}`);
    }

    const cleanedPrefs = { ...prefs, alive_ver_nonce: '', alive_ver_exp: '' };
    await appwriteAdminFetch(cfg, `/users/${encodeURIComponent(userId)}/prefs`, {
      method: 'PATCH',
      body: JSON.stringify({ prefs: cleanedPrefs }),
    }).catch(() => {});

    log(`Email verified via ALIVE token for user ${userId}`);
    return res.json({ ok: true, verified: true });
  } catch (err) {
    error(`handleConfirmVerification error: ${err?.message || err}`);
    return res.json({ error: 'Verification could not be completed.' }, 500);
  }
}

export async function handleSendRecovery({ req, res, log, error }) {
  try {
    const body = parseBody(req);
    const email = String(body.email || '').trim().toLowerCase();
    if (!email || !/^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/.test(email)) {
      return res.json({ error: 'Please enter a valid email address.' }, 400);
    }

    const cfg = getAppwriteConfig();
    if (!cfg.apiKey) {
      return res.json({ error: 'Server auth key not configured.' }, 500);
    }

    const searchRes = await appwriteAdminFetch(
      cfg,
      `/users?search=${encodeURIComponent(email)}`,
    );
    if (!searchRes.ok) {
      return res.json({ ok: true });
    }
    const listData = await searchRes.json();
    const user = (listData.users || []).find(
      (u) => String(u.email || '').trim().toLowerCase() === email,
    );

    // Always return neutral 200 to prevent account enumeration.
    if (!user) {
      return res.json({ ok: true });
    }

    const prefs = user.prefs && typeof user.prefs === 'object' ? { ...user.prefs } : {};
    const lastSentAt = Number(prefs.alive_rst_sent_at || 0);
    if (lastSentAt > 0 && Date.now() - lastSentAt < SEND_COOLDOWN_MS) {
      return res.json({ ok: true });
    }

    const nonce = crypto.randomBytes(24).toString('hex');
    const exp = Date.now() + RECOVERY_TTL_MS;
    const token = signToken(
      'ar1',
      { kind: 'rst', uid: user.$id, email, exp, n: nonce },
      deriveSigningKey(cfg.apiKey),
    );

    const updatedPrefs = {
      ...prefs,
      alive_rst_nonce: sha256Hex(nonce),
      alive_rst_exp: String(exp),
      alive_rst_sent_at: String(Date.now()),
    };
    const prefRes = await appwriteAdminFetch(
      cfg,
      `/users/${encodeURIComponent(user.$id)}/prefs`,
      { method: 'PATCH', body: JSON.stringify({ prefs: updatedPrefs }) },
    );
    if (!prefRes.ok) {
      const msg = await prefRes.text().catch(() => '');
      throw new Error(`Failed to persist recovery state (${prefRes.status}): ${msg}`);
    }

    const webBase = (process.env.APP_WEB_URL || DEFAULT_WEB_URL).replace(/\/+$/, '');
    const resetUrl =
      `${webBase}/reset-password?userId=${encodeURIComponent(user.$id)}&secret=${encodeURIComponent(token)}`;
    const html = buildBrandedEmailHtml({
      title: 'Reset Your Password',
      greetingName: user.name || email.split('@')[0],
      introParagraph:
        'We received a request to reset the password for your <strong>ALIVE Nigeria App</strong> account.',
      detailParagraph: 'Tap the button below to choose a new password:',
      ctaLabel: 'Reset My Password',
      ctaUrl: resetUrl,
      expiryNote: 'This password reset link expires in 1 hour and can only be used once.',
      securityNote:
        'If you did not request a password reset, you can safely ignore this email and your current password will remain unchanged.',
    });

    await sendResendEmail({
      to: email,
      subject: 'Reset your ALIVE Nigeria App password',
      html,
    });

    log(`Branded password recovery email sent to user ${user.$id}`);
    return res.json({ ok: true });
  } catch (err) {
    error(`handleSendRecovery error: ${err?.message || err}`);
    return res.json({ error: 'Unable to process password recovery right now.' }, 500);
  }
}

export async function handleConfirmRecovery({ req, res, log, error }) {
  try {
    const body = parseBody(req);
    const userId = String(body.userId || '').trim();
    const secret = String(body.secret || '').trim();
    const password = String(body.password || '');
    if (!userId || !secret) {
      return res.json({ error: 'Invalid password reset link parameters.' }, 400);
    }
    if (password.length < 8 || password.length > 256) {
      return res.json({ error: 'Password must be at least 8 characters long.' }, 400);
    }

    const cfg = getAppwriteConfig();
    if (!cfg.apiKey) {
      return res.json({ error: 'Server auth key not configured.' }, 500);
    }

    const payload = verifyToken(secret, 'ar1', deriveSigningKey(cfg.apiKey));
    if (!payload || payload.kind !== 'rst' || payload.uid !== userId) {
      return res.json({ error: 'This reset token has expired or is invalid.' }, 401);
    }

    const userRes = await appwriteAdminFetch(cfg, `/users/${encodeURIComponent(userId)}`);
    if (!userRes.ok) {
      return res.json({ error: 'This reset token has expired or is invalid.' }, 401);
    }
    const user = await userRes.json();
    const prefs = user.prefs && typeof user.prefs === 'object' ? { ...user.prefs } : {};
    const storedHash = String(prefs.alive_rst_nonce || '');
    const suppliedHash = sha256Hex(payload.n || '');
    const storedEmail = String(user.email || '').trim().toLowerCase();

    if (
      !storedHash ||
      storedEmail !== String(payload.email || '').trim().toLowerCase() ||
      storedHash.length !== suppliedHash.length ||
      !crypto.timingSafeEqual(Buffer.from(storedHash), Buffer.from(suppliedHash))
    ) {
      return res.json({ error: 'This reset link has already been used or expired.' }, 401);
    }

    const pwRes = await appwriteAdminFetch(
      cfg,
      `/users/${encodeURIComponent(userId)}/password`,
      { method: 'PATCH', body: JSON.stringify({ password }) },
    );
    if (!pwRes.ok) {
      const detail = await pwRes.text().catch(() => '');
      return res.json({ error: `Unable to update password (${pwRes.status}).` }, 400);
    }

    const cleanedPrefs = { ...prefs, alive_rst_nonce: '', alive_rst_exp: '' };
    await appwriteAdminFetch(cfg, `/users/${encodeURIComponent(userId)}/prefs`, {
      method: 'PATCH',
      body: JSON.stringify({ prefs: cleanedPrefs }),
    }).catch(() => {});

    // Revoke active sessions so any stolen session cannot remain open after reset
    await appwriteAdminFetch(cfg, `/users/${encodeURIComponent(userId)}/sessions`, {
      method: 'DELETE',
    }).catch(() => {});

    log(`Password reset completed via ALIVE token for user ${userId}`);
    return res.json({ ok: true, reset: true });
  } catch (err) {
    error(`handleConfirmRecovery error: ${err?.message || err}`);
    return res.json({ error: 'Unable to reset password right now.' }, 500);
  }
}
