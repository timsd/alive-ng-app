/**
 * Deletes the caller's own Appwrite auth account, revokes ALL sessions across
 * every ALIVE app, cascades cleanup to ALIVE Meet & Disciple Path, and purges
 * all user-owned database rows (preserving historical `org_office_holders`).
 *
 * Safety: strictly refuses to delete anyone other than the authenticated caller
 * (body `user_id` must equal the `x-appwrite-user-id` header).
 */
export default async ({ req, res, log, error }) => {
  if (req.method !== 'POST') {
    return res.json({ error: 'Method not allowed. Use POST.' }, 405);
  }

  const callerId = req.headers['x-appwrite-user-id'];
  if (!callerId) {
    return res.json({ error: 'Authentication required.' }, 401);
  }

  let body;
  try {
    const raw = typeof req.bodyRaw === 'string'
      ? req.bodyRaw
      : (typeof req.body === 'string' ? req.body : '{}');
    body = req.body !== null && typeof req.body === 'object'
      ? req.body
      : JSON.parse(raw || '{}');
  } catch (_) {
    body = {};
  }

  const targetId = String(body.user_id || body.userId || '').trim();
  if (!targetId) {
    return res.json({ error: 'Missing user_id.' }, 400);
  }
  if (targetId !== callerId) {
    error(`Refusing deletion: caller ${callerId} != target ${targetId}`);
    return res.json({ error: 'You can only delete your own account.' }, 403);
  }

  const apiKey =
    process.env.APPWRITE_FUNCTION_API_KEY ||
    process.env.APPWRITE_API_KEY ||
    req.headers?.['x-appwrite-key'];
  const endpoint = (
    process.env.APPWRITE_FUNCTION_API_ENDPOINT ||
    process.env.APPWRITE_ENDPOINT ||
    ''
  ).replace(/\/+$/, '');
  const project = process.env.APPWRITE_FUNCTION_PROJECT_ID || process.env.APPWRITE_PROJECT_ID;
  if (!apiKey || !endpoint || !project) {
    error('deleteAccount is not configured (missing Appwrite credentials).');
    return res.json({ error: 'Account deletion service is not configured.' }, 500);
  }

  const authHeaders = {
    'X-Appwrite-Project': project,
    'X-Appwrite-Key': apiKey,
    'Content-Type': 'application/json',
  };

  // Capture the member's details BEFORE the delete, strictly from Appwrite Auth
  let memberEmail = '';
  let memberName = '';
  try {
    const whoRes = await fetch(
      `${endpoint}/users/${encodeURIComponent(targetId)}`,
      { headers: authHeaders },
    );
    if (whoRes.ok) {
      const who = await whoRes.json();
      memberEmail = String(who?.email || '').trim();
      memberName = String(who?.name || '').trim();
    }
  } catch (lookupErr) {
    error(`Could not read the account before deletion: ${lookupErr?.message}`);
  }

  // Best-effort cross-app backend purge BEFORE destroying the shared Auth user
  // so ALIVE Meet and Disciple Path can verify the caller's JWT and wipe their
  // isolated databases & split-project SSO records too.
  const callerJwt = String(req.headers?.['x-appwrite-jwt'] || '').trim();
  const skipMeetCascade = body.skipMeetCascade === true;
  const skipDpCascade = body.skipDpCascade === true;
  if (callerJwt) {
    const cascadeTasks = [];
    if (!skipMeetCascade) {
      const meetUrl = (process.env.MEET_API_URL || 'https://meet.alivenigeria.org').replace(/\/+$/, '');
      cascadeTasks.push(
        fetch(`${meetUrl}/api/meet/cascade-delete-from-alive`, {
          method: 'POST',
          headers: {
            'Content-Type': 'application/json',
            'X-Appwrite-JWT': callerJwt,
          },
          body: JSON.stringify({}),
          signal: AbortSignal.timeout(8000),
        }).catch(() => null),
      );
    }
    if (!skipDpCascade) {
      const dpUrl = (process.env.DP_API_BASE_URL || 'https://dp-api.alivenigeria.org').replace(/\/+$/, '');
      cascadeTasks.push(
        fetch(`${dpUrl}/v1/auth/delete-account`, {
          method: 'POST',
          headers: {
            'Content-Type': 'application/json',
            'X-Appwrite-JWT': callerJwt,
          },
          body: JSON.stringify({ skipAliveDelete: true }),
          signal: AbortSignal.timeout(7000),
        }).catch(() => null),
      );
    }
    if (cascadeTasks.length > 0) {
      await Promise.allSettled(cascadeTasks);
    }
  }

  // 1. Revoke ALL active sessions across every device and app FIRST
  try {
    await fetch(
      `${endpoint}/users/${encodeURIComponent(targetId)}/sessions`,
      { method: 'DELETE', headers: authHeaders },
    );
  } catch (sessErr) {
    error(`Pre-delete session revocation note for ${targetId}: ${sessErr?.message}`);
  }

  // 2. Permanently delete the Appwrite Auth account
  const response = await fetch(
    `${endpoint}/users/${encodeURIComponent(targetId)}`,
    { method: 'DELETE', headers: authHeaders },
  );

  if (response.ok || response.status === 404) {
    log(`Deleted auth account ${targetId}`);

    // ── Server-side PII & user-data cascade cleanup (paginated, matches Privacy Policy §7.3) ──
    const dbId = process.env.APPWRITE_DATABASE_ID || '6a089307002e54291a32';
    const usersColId = process.env.APPWRITE_USERS_COLLECTION_ID || '6a08943100226f5b4963';

    const deleteDocSafe = async (colId, docId) => {
      try {
        await fetch(
          `${endpoint}/databases/${dbId}/collections/${colId}/documents/${encodeURIComponent(docId)}`,
          { method: 'DELETE', headers: authHeaders },
        );
      } catch (_) {}
    };

    const purgeCollectionByAttr = async (colId, attr = 'user_id', predicate = null) => {
      let rounds = 0;
      while (rounds < 10) {
        rounds++;
        try {
          const q = encodeURIComponent(JSON.stringify({ method: 'equal', attribute: attr, values: [targetId] }));
          const l = encodeURIComponent(JSON.stringify({ method: 'limit', values: [100] }));
          const r = await fetch(
            `${endpoint}/databases/${dbId}/collections/${colId}/documents?queries[]=${q}&queries[]=${l}`,
            { headers: authHeaders },
          );
          if (!r.ok) break;
          const data = await r.json();
          const docs = Array.isArray(data.documents) ? data.documents : [];
          const matching = predicate ? docs.filter(predicate) : docs;
          if (matching.length === 0) break;
          for (const doc of matching) {
            if (doc?.$id) await deleteDocSafe(colId, doc.$id);
          }
          if (docs.length < 100 || (predicate && matching.length < docs.length)) break;
        } catch (_) {
          break;
        }
      }
    };

    // Core profile & settings rows (including any orphan profile row matching the deleted email)
    await deleteDocSafe(usersColId, targetId);
    await deleteDocSafe('notification_settings', targetId);
    if (memberEmail) {
      try {
        const qEmail = encodeURIComponent(JSON.stringify({ method: 'equal', attribute: 'email', values: [memberEmail.toLowerCase()] }));
        const lEmail = encodeURIComponent(JSON.stringify({ method: 'limit', values: [25] }));
        const rEmail = await fetch(
          `${endpoint}/databases/${dbId}/collections/${usersColId}/documents?queries[]=${qEmail}&queries[]=${lEmail}`,
          { headers: authHeaders },
        );
        if (rEmail.ok) {
          const emailData = await rEmail.json();
          const emailDocs = Array.isArray(emailData.documents) ? emailData.documents : [];
          for (const doc of emailDocs) {
            if (doc?.$id) await deleteDocSafe(usersColId, doc.$id);
          }
        }
      } catch (_) {}
    }

    // Purge user-owned records across all personal collections (preserving org_office_holders)
    await Promise.allSettled([
      purgeCollectionByAttr('push_tokens', 'user_id'),
      purgeCollectionByAttr('reading_sessions', 'user_id'),
      purgeCollectionByAttr('chapter_readings', 'user_id'),
      purgeCollectionByAttr('study_progress', 'user_id'),
      purgeCollectionByAttr('study_sessions', 'user_id'),
      purgeCollectionByAttr('user_activities', 'user_id'),
      purgeCollectionByAttr('user_missions', 'user_id'),
      purgeCollectionByAttr('tract_progress', 'user_id'),
      purgeCollectionByAttr('user_tract_answers', 'user_id'),
      purgeCollectionByAttr('health_tracking', 'user_id'),
      purgeCollectionByAttr('prayer_activities', 'user_id'),
      purgeCollectionByAttr('private_prayer_rooms', 'host_user_id'),
      purgeCollectionByAttr('chapter_members', 'user_id'),
      purgeCollectionByAttr('memory_verses', 'user_id'),
      purgeCollectionByAttr('prayer_requests', 'user_id', (doc) => doc.is_private === true),
    ]);

    // ── Single confirmation email (sent strictly after delete succeeds) ──
    let emailSent = false;
    if (memberEmail && process.env.RESEND_API_KEY) {
      try {
        const from =
          process.env.SENDER_EMAIL || 'ALIVE Nigeria App <msg@app.alivenigeria.org>';
        const replyTo = process.env.REPLY_TO_EMAIL || 'app@alivenigeria.org';
        const rawGreeting = memberName ? memberName.split(' ')[0] : 'Friend';
        const greeting = String(rawGreeting)
          .replace(/&/g, '&amp;')
          .replace(/</g, '&lt;')
          .replace(/>/g, '&gt;')
          .replace(/"/g, '&quot;')
          .replace(/'/g, '&#39;');

        const mailRes = await fetch('https://api.resend.com/emails', {
          method: 'POST',
          headers: {
            Authorization: `Bearer ${process.env.RESEND_API_KEY}`,
            'Content-Type': 'application/json',
          },
          body: JSON.stringify({
            from,
            to: [memberEmail],
            cc: [replyTo],
            reply_to: replyTo,
            subject: 'Your ALIVE Nigeria account has been closed',
            html: `
              <p>Hello ${greeting},</p>
              <p>Your ALIVE Nigeria account has been closed at your request.</p>
              <p>Your profile, sessions, and sign-in details have been removed across all connected ALIVE apps. This also
                 means you will no longer receive ministry reminders or updates
                 on this account.</p>
              <p>All associated profile data, reading history, and achievements have been permanently erased. Please note that this action is irreversible and no account restoration is possible.</p>
              <p>If you wish to return to ALIVE Nigeria in the future, you are always welcome to register afresh with a new account on a clean slate at <a href="https://app.alivenigeria.org">app.alivenigeria.org</a>.</p>
              <p>&mdash; ALIVE Nigeria</p>
            `.replace(/\n\s+/g, ' '),
          }),
        });
        emailSent = mailRes.ok;
        if (!mailRes.ok) {
          error(`Confirmation email not sent (${mailRes.status}): ` +
            `${(await mailRes.text()).slice(0, 200)}`);
        }
      } catch (mailErr) {
        error(`Confirmation email failed: ${mailErr?.message}`);
      }
    }

    return res.json({ ok: true, deleted: true, user_id: targetId, email_sent: emailSent });
  }

  const text = await response.text();
  error(`Account deletion failed (${response.status}): ${text}`);
  return res.json({ error: 'Failed to delete account.' }, 502);
};
