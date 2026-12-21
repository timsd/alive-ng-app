class AppwriteBackendConfig {
  static const String endpoint = String.fromEnvironment(
    'APPWRITE_ENDPOINT',
    defaultValue: 'https://api.alivenigeria.org/v1',
  );
  /// Always-on Coolify Node API (`https://pay.alivenigeria.org`) serving
  /// Payments, Paystack Webhooks, LiveKit Tokens/Broadcast, Google Auth, Push,
  /// Email, and Account Deletion with zero sleep and zero serverless cold
  /// starts. Automatically falls back to Appwrite Functions if unreachable.
  static const String alwaysOnApiUrl = String.fromEnvironment(
    'ALIVE_API_URL',
    defaultValue: String.fromEnvironment(
      'PAYMENT_API_URL',
      defaultValue: 'https://pay.alivenigeria.org',
    ),
  );
  /// Dedicated Media & AI Worker (`https://media.alivenigeria.org`) serving
  /// `/api/podcasts/transcribe`, `/api/admin/extract-format-pdf`, and `/api/translate`
  /// with ffmpeg + Gemini AI, completely isolated from payment keys.
  static const String mediaApiUrl = String.fromEnvironment(
    'MEDIA_API_URL',
    defaultValue: 'https://media.alivenigeria.org',
  );
  static const String projectId = String.fromEnvironment(
    'APPWRITE_PROJECT_ID',
    defaultValue: '6a3bef53002f5090dedf',
  );
  static const String databaseId = String.fromEnvironment(
    'APPWRITE_DATABASE_ID',
    defaultValue: '6a089307002e54291a32',
  );
  static const String fcmProviderId = String.fromEnvironment(
    'APPWRITE_FCM_PROVIDER_ID',
    defaultValue: '6a0cbd1600215f960c03',
  );
  static const String appwritePushProviderId = String.fromEnvironment(
    'APPWRITE_PUSH_PROVIDER_ID',
    defaultValue: 'appwrite_push',
  );
  static const String pushEndpoint = String.fromEnvironment(
    'APPWRITE_PUSH_ENDPOINT',
    defaultValue: 'mqtts://api.alivenigeria.org:8883',
  );

  // Push is native-only.
  //
  // Browsers were never a working push channel: minting a web token needs a
  // Firebase *Web app*, a VAPID key and a registered service worker, and none
  // were ever provisioned. Supporting it cost a service worker that had to be
  // excluded from the cache-clearing in web/index.html, a second token path,
  // and seven build-time dart-defines that were always empty. That is removed.
  //
  // The web build still gets reminders, via flutter_local_notifications in the
  // page -- see NotificationService, which logs why no push token exists rather
  // than failing silently. Native builds get a real FCM device token from
  // google-services.json / GoogleService-Info.plist.
  static const String usersCollectionId = '6a08943100226f5b4963';
  static const String chatChannelsCollectionId = '6a08f1c70032affbc00d';
  /// One row per person per office. The server-side source of truth for
  /// office-based access control (see OfficeAccessService).
  static const String orgOfficeHoldersCollectionId = 'org_office_holders';
  static const String orgOfficesCollectionId = 'org_offices';
  static const String chatMessagesCollectionId = '6a08e25e0034f79fcd2f';
  static const String messageTagsCollectionId = '6a08f391001a5c02aaa9';
  static const String generalChatRoomId = '6a08e02b000b15bb588b';
  static const String chatFilesBucketId = '6a08f51f002d2baf5e78';
  static const String profileFilesBucketId = 'profile_files';
  static const String boardDocumentsBucketId = 'board_documents';
  static const String tractFilesBucketId = 'tract_files';
  static const String podcastMediaBucketId = 'podcast_media';
  static const String contentMediaBucketId = 'content_media';
  static const String meetingFilesBucketId = 'meeting_files';
  static const String systemExportsBucketId = 'system_exports';
  static const String appReleasesBucketId = 'app_releases';
  static const String createLiveKitTokenFunctionId = '6a08e9010035dc8c1e51';
  static const String startLiveKitBroadcastFunctionId =
      'start_livekit_broadcast';
  static const String paystackPaymentsFunctionId = 'paystack_payments';
  static const String paystackWebhookFunctionId = 'paystack_webhook';
  static const String sendEmailFunctionId = 'send_email';
  static const String sendPushFunctionId = 'send_push';
  static const String deleteAccountFunctionId = 'delete_account';
  static const String googleNativeAuthFunctionId = 'google_native_auth';
  static const String googleWebClientId = String.fromEnvironment(
    'GOOGLE_WEB_CLIENT_ID',
    defaultValue:
        '234909240985-1dernhsf9qmkau7idp4hn1nudegpd5ju.apps.googleusercontent.com',
  );
  static const String mobileOauthCallbackUrl =
      'https://app.alivenigeria.org/oauth-callback.html';
  static const String adminTeamId = '6a098ba2001455c27fdb';
  static const String approvalTokensCollectionId = 'approval_tokens_v2';
  static const String donationRecordsCollectionId = 'donation_records';
  static const String projectsCollectionId = 'projects';
  static const String downloadableMaterialsCollectionId =
      'downloadable_materials';
  static const String materialDownloadsCollectionId = 'material_downloads';
  static const String paymentLogsCollectionId = 'payment_logs';
  static const String giftSubmissionsCollectionId = 'gift_submissions';
  static const String appSettingsCollectionId = 'app_settings';
  static const String billboardSubmissionsCollectionId =
      'billboard_submissions';
  static const String boardReportsCollectionId = 'board_reports';
  static const String boardDocumentsCollectionId = 'board_documents';
  static const String boardDecisionsCollectionId = 'board_decisions';
  static const String prayerRequestsCollectionId = 'prayer_requests';
  static const String prayerInteractionsCollectionId = 'prayer_interactions';
  static const String prayerStrengtheningFeedCollectionId =
      'prayer_strengthening_feed';
  static const String testimoniesCollectionId = 'testimonies';
  static const String privatePrayerRoomsCollectionId = 'private_prayer_rooms';
  static const String prayerTestimoniesCollectionId = 'prayer_testimonies';
  static const String pushTokensCollectionId = 'push_tokens';
  static const String notificationSettingsCollectionId =
      'notification_settings';
  static const String adminNotificationsCollectionId = 'admin_notifications';
  static const String analyticsEventsCollectionId = 'analytics_events';
  static const String userActivitiesCollectionId = 'user_activities';
  static const String readingSessionsCollectionId = 'reading_sessions';
  static const String chapterReadingsCollectionId = 'chapter_readings';
  static const String chaptersCollectionId = 'chapters';
  static const String chapterMembersCollectionId = 'chapter_members';
  static const String chapterActivitiesCollectionId = 'chapter_activities';
  static const String chapterTasksCollectionId = 'chapter_tasks';
  static const String chapterReportsCollectionId = 'chapter_reports';
  static const String eventsCollectionId = 'events';
  static const String announcementsCollectionId = 'announcements';
  static const String contentPagesCollectionId = 'content_pages';
  static const String dynamicContentCollectionId = 'dynamic_content';
  static const String featuredContentCollectionId = 'featured_content';
  static const String booksCollectionId = 'books';
  static const String articlesCollectionId = 'articles';
  static const String videosCollectionId = 'videos';
  static const String studyGuidesCollectionId = 'study_guides';
  static const String studyLessonsCollectionId = 'study_lessons';
  static const String studyQuestionsCollectionId = 'study_questions';
  static const String studyProgressCollectionId = 'study_progress';
  static const String studySessionsCollectionId = 'study_sessions';
  static const String taskAssignmentsCollectionId = 'task_assignments';
  static const String dailyVersesCollectionId = 'daily_verses';
  static const String memoryVersesCollectionId = 'memory_verses';
  static const String prayerActivitiesCollectionId = 'prayer_activities';
  static const String serviceProjectsCollectionId = 'service_projects';
  static const String kidsStoriesCollectionId = 'kids_stories';
  static const String kidsMissionsCollectionId = 'kids_missions';
  static const String learningResourcesCollectionId = 'learning_resources';
  static const String discipleshipContactsCollectionId =
      'discipleship_contacts';
  static const String contactInteractionsCollectionId = 'contact_interactions';
  static const String discipleshipStudySessionsCollectionId =
      'discipleship_study_sessions';
  static const String discipleshipPrayerRequestsCollectionId =
      'discipleship_prayer_requests';
  static const String progressMilestonesCollectionId = 'progress_milestones';
  static const String discipleshipReportsCollectionId = 'discipleship_reports';
  static const String leadershipRecordsCollectionId = 'leadership_records';
  static const String leadershipTransitionsCollectionId =
      'leadership_transitions';
  static const String leadershipHistoryCollectionId = 'leadership_history';
  static const String meetingFilesCollectionId = 'meeting_files';
  static const String missionsCollectionId = 'missions';
  static const String userMissionsCollectionId = 'user_missions';
  static const String tractsCollectionId = 'tracts';
  static const String tractContentsCollectionId = 'tract_contents';
  static const String tractCategoriesCollectionId = 'tract_categories';
  static const String tractProgressCollectionId = 'tract_progress';
  static const String userTractAnswersCollectionId = 'user_tract_answers';
  static const String officerRegistryCollectionId = 'officer_registry';
  static const String podcastsCollectionId = 'podcasts';
  static const String podcastEpisodesCollectionId = 'podcast_episodes';
  static const String podcastCategoriesCollectionId = 'podcast_categories';
  static const String audioOptimizationJobsCollectionId =
      'audio_optimization_jobs';
  static const String healthTrackingCollectionId = 'health_tracking';
  static const String userSubmittedRecipesCollectionId =
      'user_submitted_recipes';
  static const String userSubmittedHealthTipsCollectionId =
      'user_submitted_health_tips';
  /// The link the recovery email points at.
  ///
  /// Uses clean path-based URLs (no hash `/#/`). The app calls
  /// `usePathUrlStrategy()` in main.dart so Flutter Web uses HTML5 history
  /// instead of hash-based URL fragments.
  ///
  /// Path-based URLs are required for:
  /// - Android App Links (.well-known/assetlinks.json matching)
  /// - iOS Universal Links
  /// - Email client compatibility (Outlook strips URL fragments after `#`)
  ///
  /// Nginx is configured with `try_files $uri $uri/ /index.html;` which
  /// serves index.html for any path, so go_router handles all routes.
  ///
  /// Appwrite appends `?userId=..&secret=..` to whatever this is set to,
  /// giving `https://app.alivenigeria.org/reset-password?userId=..&secret=..`.
  static const String passwordRecoveryUrl =
      'https://app.alivenigeria.org/reset-password';

  /// The link Appwrite's email verification mail points at.
  /// Appwrite appends `?userId=..&secret=..`, giving
  /// `https://app.alivenigeria.org/verify-email?userId=..&secret=..`.
  static const String emailVerificationUrl =
      'https://app.alivenigeria.org/verify-email';
  static const String oauthSuccessUrl = 'https://app.alivenigeria.org/home';
  static const String oauthFailureUrl = 'https://app.alivenigeria.org/auth';

  /// Monitored support mailbox. Every transactional email sent through the
  /// `send_email` Appwrite Function is configured with this address as its
  /// Reply-To so donor/member replies reach a human inbox.
  ///
  /// NOTE: only `app.alivenigeria.org` is verified for *sending* in Resend, so
  /// this address must never be used as a `From` value.
  static const String supportEmail = 'app@alivenigeria.org';

  static const String _superAdminEmailsRaw = String.fromEnvironment(
    'APPWRITE_SUPER_ADMIN_EMAILS',
    defaultValue:
        'alivenigeria2011@gmail.com,dammyolodude@gmail.com,app@alivenigeria.org',
  );

  static List<String> get superAdminEmails => _superAdminEmailsRaw
      .split(',')
      .map((e) => e.trim().toLowerCase())
      .where((e) => e.isNotEmpty)
      .toList();

  static bool isSuperAdminEmail(String? email) {
    if (email == null || email.trim().isEmpty) return false;
    final normalized = email.trim().toLowerCase();
    return superAdminEmails.contains(normalized);
  }
}
