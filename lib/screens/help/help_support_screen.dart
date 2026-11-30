import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../config/appwrite_backend_config.dart';
import '../../l10n/localized_content_catalog.dart';
import '../../services/appwrite_client.dart';
import '../../providers/language_provider.dart';
import '../../services/appwrite_facade.dart';
import '../../utils/responsive_utils.dart';
import '../../utils/layout_fix_utils.dart';
import '../../widgets/custom_card.dart';
import '../../widgets/custom_app_bar.dart';
import '../../widgets/inline_translate_widget.dart';

class HelpSupportScreen extends ConsumerStatefulWidget {
  final bool loadRemoteConfig;

  const HelpSupportScreen({
    super.key,
    this.loadRemoteConfig = true,
  });

  @override
  ConsumerState<HelpSupportScreen> createState() => _HelpSupportScreenState();
}

class _HelpSupportScreenState extends ConsumerState<HelpSupportScreen>
    with TickerProviderStateMixin {
  late TabController _tabController;
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  String _selectedCategory = 'All';
  String _selectedFeedbackType = 'General';

  String _supportEmail = AppwriteBackendConfig.supportEmail;
  String _supportPhone = '+2347068548865';
  String _supportWebsite = 'https://www.alivenigeria.org';
  String _officeHoursSunThu = '9:00 AM - 5:00 PM';
  String _officeHoursFri = '9:00 AM - 2:00 PM';
  String? _officeHoursSat;
  List<FAQItem>? _remoteFaqs;

  final List<TextEditingController> _feedbackControllers = [
    TextEditingController(), // email
    TextEditingController(), // message
  ];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
    _tabController.addListener(() {
      setState(() {});
    });
    _searchController.addListener(() {
      setState(() {
        _searchQuery = _searchController.text.toLowerCase();
      });
    });
    if (widget.loadRemoteConfig) {
      _loadRemoteSupportConfig();
    }
  }

  Future<void> _loadRemoteSupportConfig() async {
    try {
      final tables = TablesDB(appwriteClient);
      final res = await tables.listRows(
        databaseId: AppwriteBackendConfig.databaseId,
        tableId: AppwriteBackendConfig.appSettingsCollectionId,
        queries: [
          Query.equal('key', [
            'support_email',
            'support_phone',
            'support_website',
            'support_office_hours_sun_thu',
            'support_office_hours_fri',
            'support_office_hours_sat',
            'help_support_faqs',
          ]),
          Query.limit(20),
        ],
      );
      if (!mounted) return;
      String? email;
      String? phone;
      String? website;
      String? sunThu;
      String? fri;
      String? sat;
      List<FAQItem>? parsedFaqs;

      for (final row in res.rows) {
        if (row.data['is_active'] == false) continue;
        final key = (row.data['key'] ?? '').toString();
        final value = (row.data['value'] ?? '').toString().trim();
        if (value.isEmpty) continue;
        switch (key) {
          case 'support_email':
            email = value;
          case 'support_phone':
            phone = value;
          case 'support_website':
            website = value;
          case 'support_office_hours_sun_thu':
            sunThu = value;
          case 'support_office_hours_fri':
            fri = value;
          case 'support_office_hours_sat':
            sat = value;
          case 'help_support_faqs':
            try {
              final decoded = jsonDecode(value);
              if (decoded is List) {
                final items = decoded
                    .whereType<Map>()
                    .map((m) => FAQItem(
                          question: (m['question'] ?? '').toString(),
                          answer: (m['answer'] ?? '').toString(),
                          category: (m['category'] ?? 'General').toString(),
                        ))
                    .where((f) => f.question.isNotEmpty && f.answer.isNotEmpty)
                    .toList();
                if (items.isNotEmpty) parsedFaqs = items;
              }
            } catch (_) {}
        }
      }

      setState(() {
        if (email != null) _supportEmail = email;
        if (phone != null) _supportPhone = phone;
        if (website != null) _supportWebsite = website;
        if (sunThu != null) _officeHoursSunThu = sunThu;
        if (fri != null) _officeHoursFri = fri;
        if (sat != null) _officeHoursSat = sat;
        if (parsedFaqs != null) _remoteFaqs = parsedFaqs;
      });
    } catch (_) {}
  }

  @override
  void dispose() {
    _tabController.dispose();
    _searchController.dispose();
    for (var controller in _feedbackControllers) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final translate = ref.watch(translationProvider);
    final theme = Theme.of(context);

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: CustomAppBar(
        title: translate('help_support'),
        showBackButton: true,
        bottom: TabBar(
          controller: _tabController,
          indicatorColor: theme.colorScheme.primary,
          labelColor: theme.colorScheme.primary,
          unselectedLabelColor: theme.colorScheme.onSurfaceVariant,
          labelStyle: theme.textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w700,
          ),
          unselectedLabelStyle: theme.textTheme.labelLarge,
          tabs: [
            Tab(
              icon: const Icon(Icons.help_outline),
              text: translate('faq'),
            ),
            Tab(
              icon: const Icon(Icons.book_outlined),
              text: translate('guides'),
            ),
            Tab(
              icon: const Icon(Icons.contact_support),
              text: translate('contact'),
            ),
            Tab(
              icon: const Icon(Icons.feedback_outlined),
              text: translate('feedback'),
            ),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          RefreshIndicator(
            onRefresh: _loadRemoteSupportConfig,
            child: _buildFAQTab(context, translate),
          ),
          RefreshIndicator(
            onRefresh: _loadRemoteSupportConfig,
            child: _buildGuidesTab(context, translate),
          ),
          RefreshIndicator(
            onRefresh: _loadRemoteSupportConfig,
            child: _buildContactTab(context, translate),
          ),
          _buildFeedbackTab(context, translate),
        ],
      ),
    );
  }

  Widget _buildFAQTab(BuildContext context, String Function(String) translate) {
    final defaultFaqs = [
      // 1. General & Chapters
      FAQItem(
        question: 'How do I join or transfer to a local ALIVE chapter?',
        answer:
            'Navigate to the "Chapters" section on the Home screen or More menu. Browse the directory of university and state chapters across Nigeria, and tap "Join Chapter". If you relocate or transfer chapters, you can update your primary chapter anytime from your Profile screen.',
        category: 'General',
      ),
      FAQItem(
        question: 'Does ALIVE Nigeria work offline without internet?',
        answer:
            'Yes! The Bible reader, Instant Word Memory Game (including My Verse Pack and Curated Bundles), downloaded gospel tracts, cached audio podcasts, study guides, and saved Health+ recipes work seamlessly offline. When an internet connection is re-established, your Bible Game progress, custom packs, study achievements, and prayer logs synchronize automatically in the background with your account.',
        category: 'General',
      ),
      FAQItem(
        question: 'What do the different user roles mean in the app?',
        answer:
            'User roles reflect ministry assignments: Member (fellowship and general participation), Chapter Leader / Worker (coordinating local chapter activities), Coordinator (regional/functional discipleship lead), Director (national and departmental leadership), and Board of Trustees (governance & board administration).',
        category: 'General',
      ),

      // 2. Conferencing (ALIVE Meet)
      FAQItem(
        question: 'How do I join or start a meeting on ALIVE Meet?',
        answer:
            'Tap "ALIVE Meet" from the Home quick actions, drawer, or open a shared meeting link. Enter the room code or title, test your camera and microphone in the pre-join lobby, and tap "Join Meeting". Hosts can initiate secure plenary meetings with one tap.',
        category: 'Conferencing',
      ),
      FAQItem(
        question: 'How does the Waiting Room work in ALIVE Meet?',
        answer:
            'When a meeting host enables the Waiting Room in meeting settings, new attendees wait in a secure lobby until admitted by the meeting host or co-host. This provides security and order for committee and leadership discussions.',
        category: 'Conferencing',
      ),
      FAQItem(
        question: 'How do I switch between Gallery View and List View on ALIVE Meet?',
        answer:
            'Tap the "Gallery" or "List View" icon on the bottom control bar to toggle views. Gallery View arranges active video streams in an interactive video tile grid, while List View displays presentations, screen shares, and detailed participant status.',
        category: 'Conferencing',
      ),
      FAQItem(
        question: 'Can I share my screen and record meeting minutes?',
        answer:
            'Yes! Hosts and permitted attendees can tap "Share" to broadcast presentations. During leadership and Board meetings, ALIVE Scribe automatically captures notes and minutes, auto-saving documents directly to Meeting File Sharing.',
        category: 'Conferencing',
      ),

      // 3. Prayer & Testimonies
      FAQItem(
        question: 'Where do my prayer requests go, and who can see them?',
        answer:
            'Public prayer requests appear on the community Prayer Wall where members nationwide can intercede for you. You can also submit requests anonymously. Requests created within Private Prayer Rooms are strictly restricted to authorized room members.',
        category: 'Prayer',
      ),
      FAQItem(
        question: 'When a prayer is answered, where does it go?',
        answer:
            'When you tap "Mark as Answered", you can write a praise testimony celebrating God\'s faithfulness. Answered prayers move into the dedicated "Answered" tab on the Prayer Wall and the Discipleship Tracker with a green praise badge so all brethren can rejoice with you.',
        category: 'Prayer',
      ),
      FAQItem(
        question: 'What are Private Prayer Rooms and who can access them?',
        answer:
            'Private Prayer Rooms are confidential intercession spaces for Directors, Chapter Leaders, Coordinators, Board of Directors, Trustees, Admins, and invited members. Requests shared inside a Private Prayer Room are strictly restricted to authorized room members and never appear on the public Prayer Wall.',
        category: 'Prayer',
      ),
      FAQItem(
        question: 'How do I create or pray in a Private Prayer Room?',
        answer:
            'Open Prayer and tap "Private Rooms" (or the Private Prayer Rooms icon in the Prayer Wall bar). Authorized leaders can tap "+" to create a new room with a name and purpose, edit or delete rooms they manage, post private prayer requests, intercede for room members, and mark answered prayers.',
        category: 'Prayer',
      ),
      FAQItem(
        question: 'How does the intercession counter ("I Prayed for This") work?',
        answer:
            'When you tap "Pray" on any prayer card, the intercession counter increments and the requester receives an encouraging notification that a brother or sister has prayed for their request.',
        category: 'Prayer',
      ),

      // 4. Discipleship Tracker
      FAQItem(
        question: 'What is the Discipleship Tracker and who is it for?',
        answer:
            'The Discipleship Tracker equips every Adventist young adult to mentor seekers and new believers. You can register contacts, track spiritual stages (Prospect, Contact, Discipleship, Baptized, Discipler), schedule Bible studies, log prayer points, and submit monthly discipleship reports.',
        category: 'Discipleship',
      ),
      FAQItem(
        question: 'How do I request deletion of a disciple contact?',
        answer:
            'To ensure data integrity, disciple-makers can submit a deletion request with an explanatory note (e.g., contact relocated, duplicate entry). Coordinators and Directors review and approve or reject these requests in the Discipleship Operations Hub.',
        category: 'Discipleship',
      ),

      // 5. Study, Bible & Tracts
      FAQItem(
        question: 'What Bible versions and indigenous translations are available?',
        answer:
            'The Bible Reader includes King James Version (KJV), New King James (NKJV), New International Version (NIV), American Standard Version (ASV), and complete Nigerian indigenous translations: Yoruba (Bibeli Mimo), Igbo (Bible Nso), and Hausa (Littafi Mai Tsarki).',
        category: 'Study',
      ),
      FAQItem(
        question: 'How do I play the Instant Word Memory Game?',
        answer:
            'Choose from three modes at the top of the Bible Game: Voice (recite the verse aloud word-for-word matching your selected Bible version such as KJV, NKJV, or NIV), Fill Gaps (type missing words with a live X/Y right progress bar — exact matches turn green and lock, while wrong words turn red and lock for the rest of that pass; on Attempts 1 and 2 all blanks clear for your next retry), and Ref (Reference Challenge, where you read a verse and either Arrange Reference using Book & Number tiles or Read & Type Reference). After 3 failed attempts, you can unlock a -2 pts reveal/hint with Word-by-Word Verse Analysis (green = accurate, amber = missed, red = extra). Master verses to earn flying-star score bursts and unlock 7 Game Badges — tap the top score bar anytime to view your Badges.',
        category: 'Study',
      ),
      FAQItem(
        question: 'Can I customize Fill Gaps difficulty or meditate on a verse before testing?',
        answer:
            'Yes! Tap the Bible Game Hub (Settings icon) to adjust both: (1) Turn on Meditation Preview (10s, 15s, 20s, or 30s countdown) to read and listen via Text-to-Speech before Voice or Fill Gaps starts, with Pause, +10s, and Skip controls. (2) Adjust Fill Gaps Difficulty with the slider from 15% up to 100% words hidden, or tap a quick preset (15% Easy, 30% Standard, 60% Hard, or 100% Master).',
        category: 'Study',
      ),
      FAQItem(
        question: 'How do My Verse Pack and Curated Verse Bundles work?',
        answer:
            'Open the Bible Game Hub to access "My Pack" and "Bundles". In My Pack, use the offline From/To Book, Chapter, and Verse range picker to add your own single verses or multi-verse passages (e.g., Proverbs 3:5-6). In Bundles, explore 16 Curated Topical Bundles (160 Scriptures including God\'s Leading & The Good Shepherd, Biblical Manhood, Godly Womanhood, Biblical Parenting & Legacy, Godly Character & Integrity, Faith, Prayer, and more), add extra passages to any bundle, or create your own Custom Bundles. Switch your Active Verse Source between ALIVE Default Pool, My Verse Pack, My Verse Bundles, or Combined — everything works 100% offline and syncs automatically to the cloud in the background when online.',
        category: 'Study',
      ),
      FAQItem(
        question: 'How do I add, resize, or remove the Daily Verse Home Screen Widget?',
        answer:
            'Right after the onboarding App Tour (or anytime from the Daily Verse card on Home, or Profile > Notification Settings > Daily Verse Home Screen Widget), tap "Add to Home" to pin ALIVE Daily Verse directly if your phone launcher supports one-tap pinning. You can also add it manually: touch and hold an empty space on your Home Screen, tap Widgets, locate ALIVE Nigeria, and drag ALIVE Daily Verse onto your screen. Drag its edges to resize it and display more of longer verses. Lock Screen widget support depends on your phone brand and OS version. To remove it anytime, touch and hold the widget and tap Remove (or drag it to Remove) — this never deletes your app or progress.',
        category: 'Study',
      ),
      FAQItem(
        question: 'How do I get daily reminders to keep my Bible Game streak alive?',
        answer:
            'Go to Profile > Notification Settings > Daily Reminders and make sure "Bible Game Streak Reminder" is turned on. You will receive a gentle daily evening nudge at your chosen Evening Reminder Time so you never lose your Scripture memorization momentum.',
        category: 'Settings',
      ),
      FAQItem(
        question: 'Can I download gospel tracts and share them?',
        answer:
            'Yes! Gospel tracts can be read interactively with reflection questions, downloaded as full-color high-resolution PDFs for print outreach, or shared as digital links with friends on WhatsApp and social media.',
        category: 'Study',
      ),
      FAQItem(
        question: 'How do Interactive Lessons work?',
        answer:
            'Interactive Lessons guide you through structured, topic-by-topic doctrinal and devotional studies. You answer reflection questions at the end of each section, track chapter completion, and earn study milestone badges.',
        category: 'Study',
      ),

      // 6. Health+
      FAQItem(
        question: 'What is Health+ and are all recipes plant-based?',
        answer:
            'Health+ promotes total wellness through wholesome 100% plant-based recipes crafted from authentic Nigerian produce (beans, grains, tubers, indigenous vegetables), alongside natural therapeutic remedies for common conditions.',
        category: 'Health',
      ),
      FAQItem(
        question: 'Can I submit my own healthy recipes?',
        answer:
            'Yes! Tap "Submit Recipe" in the Health+ area to contribute your favorite plant-based dish. Once reviewed by the Health Ministries team, your recipe will be published to the entire community.',
        category: 'Health',
      ),

      // 7. Giving & Financial Support
      FAQItem(
        question: 'Is giving on the ALIVE Nigeria app secure?',
        answer:
            'All donations are processed securely through certified, bank-grade Paystack gateways supporting debit cards, bank transfers, and USSD. Your payment information is never stored on the device or application servers.',
        category: 'Giving',
      ),
      FAQItem(
        question: 'Can I split my donation across multiple ministry projects?',
        answer:
            'Yes! You can designate your gift to General Ministry, Tracts & Literature, Missions, or Campus Outreaches, or specify custom percentage splits across projects on the Donation screen.',
        category: 'Giving',
      ),
      FAQItem(
        question: 'How do I donate non-monetary items (vehicles, equipment, books)?',
        answer:
            'Tap "Non-Monetary Gifts" on the Donation screen to submit details of physical equipment, vehicles, books, or property you wish to consecrate for missionary service. The administrative team will contact you to coordinate delivery.',
        category: 'Giving',
      ),

      // 8. Account & Settings
      FAQItem(
        question: 'How do I reset my password?',
        answer:
            'On the sign-in screen, tap "Forgot Password" and enter your registered email address. You will receive a secure password reset link to create a new password.',
        category: 'Account',
      ),
      FAQItem(
        question: 'How do I change the app language?',
        answer:
            'Tap the language translation icon in the top app bar or visit Settings to toggle between English, Yoruba, Igbo, and Hausa.',
        category: 'Settings',
      ),
      FAQItem(
        question: 'How do I customize my notification preferences?',
        answer:
            'Go to Profile > Notification Settings to toggle push alerts for daily verses, chapter broadcasts, prayer wall updates, meeting reminders, and monthly support reminders.',
        category: 'Settings',
      ),
    ];
    final faqs = _remoteFaqs ?? defaultFaqs;

    var filteredFaqs = faqs.where((faq) {
      final matchesSearch = faq.question.toLowerCase().contains(_searchQuery) ||
          faq.answer.toLowerCase().contains(_searchQuery);
      final matchesCategory =
          _selectedCategory == 'All' || faq.category == _selectedCategory;
      return matchesSearch && matchesCategory;
    }).toList();

    return LayoutFixUtils.safeColumn(
      padding: ResponsiveUtils.getResponsivePadding(context),
      children: [
        // Search Bar
        Container(
          margin: EdgeInsets.only(
              bottom: ResponsiveUtils.getResponsiveSpacing(context, 16)),
          child: TextField(
            controller: _searchController,
            decoration: InputDecoration(
              hintText: translate('search_faq'),
              prefixIcon: const Icon(Icons.search),
              suffixIcon: _searchQuery.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear),
                      onPressed: () => _searchController.clear(),
                    )
                  : null,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              filled: true,
              fillColor: Theme.of(context).colorScheme.surface,
            ),
          ),
        ),
        // FAQ Categories
        _buildFAQCategories(context, translate, faqs),
        SizedBox(height: ResponsiveUtils.getResponsiveSpacing(context, 16)),
        // FAQ List
        if (filteredFaqs.isEmpty)
          Center(
            child: Padding(
              padding: const EdgeInsets.all(32.0),
              child: Column(
                children: [
                  Icon(Icons.search_off,
                      size: 48, color: Theme.of(context).colorScheme.onSurfaceVariant),
                  const SizedBox(height: 16),
                  Text(translate('no_results_found'),
                      style: Theme.of(context).textTheme.bodyLarge),
                ],
              ),
            ),
          )
        else
          ...filteredFaqs.map((faq) => _buildFAQItem(context, faq)),
      ],
    );
  }

  Widget _buildFAQCategories(BuildContext context,
      String Function(String) translate, List<FAQItem> faqs) {
    final langCode = ref.watch(localeProvider).languageCode;
    final categories = ['All', ...faqs.map((faq) => faq.category).toSet()];

    return SizedBox(
      height: ResponsiveUtils.getResponsiveValue<double>(
        context: context,
        mobile: 50,
        tablet: 50 * 1.2,
        desktop: 50 * 1.4,
      ),
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        itemCount: categories.length,
        itemBuilder: (context, index) {
          final category = categories[index];
          return Container(
            margin: EdgeInsets.only(
                right: ResponsiveUtils.getResponsiveSpacing(context, 8)),
            child: FilterChip(
              label: Text(
                LocalizedContentCatalog.helpCategory(category, langCode),
              ),
              selected: _selectedCategory == category,
              onSelected: (selected) {
                setState(() {
                  _selectedCategory = category;
                });
              },
              side: BorderSide(
                color: _selectedCategory == category
                    ? Theme.of(context).colorScheme.primary
                    : Theme.of(context).colorScheme.outlineVariant,
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildFAQItem(BuildContext context, FAQItem faq) {
    final langCode = ref.watch(localeProvider).languageCode;
    return CustomCard(
      margin: EdgeInsets.only(
          bottom: ResponsiveUtils.getResponsiveSpacing(context, 12)),
      child: Material(
        type: MaterialType.transparency,
        child: ExpansionTile(
          title: Text(
            faq.question,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
          ),
          subtitle: Text(
            LocalizedContentCatalog.helpCategory(faq.category, langCode),
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: Theme.of(context).colorScheme.primary,
                ),
          ),
          children: [
            Padding(
              padding: ResponsiveUtils.getResponsivePadding(context),
              child: InlineTranslateWidget(
                text: faq.answer,
                textStyle: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGuidesTab(
      BuildContext context, String Function(String) translate) {
    final guides = [
      GuideItem(
        title: 'ALIVE Meet: Video Conferencing & Breakout Rooms',
        description:
            'Join, host, and collaborate in secure plenary meetings and breakout sessions.',
        icon: Icons.video_camera_front_rounded,
        color: const Color(0xFF2563EB),
        steps: [
          'Open ALIVE Meet from the Home quick actions, drawer, or tap a shared meeting link.',
          'Enter the meeting title or room code, and configure your camera and microphone in the pre-join lobby.',
          'If the host enabled the Waiting Room, relax while the host or co-host admits you into the session.',
          'Use the docked control bar to toggle audio/video, share your screen, raise your hand, or open in-meeting chat.',
          'Tap "Gallery" to see an interactive video tile grid of all participants, or "List View" for screen presentations.',
          'Participate in assigned Breakout Rooms for focused committee discussions or prayer bands.',
          'Meeting hosts can trigger ALIVE Scribe to automatically transcribe notes, record minutes, and sync files to cloud storage.',
        ],
      ),
      GuideItem(
        title: 'Discipleship Tracker: Mentoring & Milestones',
        description:
            'Track seeker contacts, Bible study progress, interactions, and monthly officer reports.',
        icon: Icons.trending_up_rounded,
        color: const Color(0xFF0D9488),
        steps: [
          'Access the Discipleship Tracker from the Home screen or navigation menu.',
          'Tap "+" to register a new seeker or contact with initial spiritual details and level.',
          'Guide contacts through progressive stages: Prospect -> Contact -> Discipleship -> Baptized -> Discipler.',
          'Tap a contact card to log personal interactions (phone calls, in-person visits, prayer sessions) with notes and duration.',
          'Record Bible study sessions with ratings, lesson topics, and completion status.',
          'Maintain personal prayer requests for each contact, and celebrate God\'s answers in the "Answered" tab.',
          'Officers and coordinators can generate and dispatch monthly discipleship reports directly to regional leadership.',
        ],
      ),
      GuideItem(
        title: 'Prayer Wall & Testimonies',
        description:
            'Share public or anonymous prayer requests, intercede for others, and celebrate praise reports.',
        icon: Icons.volunteer_activism_rounded,
        color: const Color(0xFFE11D48),
        steps: [
          'Open Prayer from the navigation bar or home screen to access the Prayer Wall.',
          'Tap "New Prayer" to submit a request. Choose between public posting or anonymous submission.',
          'Intercede for brethren by tapping "Pray" on any prayer card to increment the community prayer count.',
          'When God answers your prayer, tap "Mark Answered" on your card to share your testimony and date of breakthrough.',
          'Switch to the "Answered" tab on the Prayer Wall to rejoice with brethren over all recorded testimonies.',
        ],
      ),
      GuideItem(
        title: 'Private Prayer Rooms',
        description:
            'Confidential intercession chambers for leadership teams, pastoral care, and invited prayer partners.',
        icon: Icons.lock_person_rounded,
        color: const Color(0xFF7C3AED),
        steps: [
          'Open Prayer from the navigation bar and tap "Private Rooms" (or tap the Private Prayer Rooms icon in the Prayer Wall AppBar).',
          'Select an existing Private Prayer Room you belong to, or tap "+" (for Directors, Chapter Leaders, Coordinators, Trustees, and Admins) to create a new room with a name and purpose.',
          'Post confidential prayer requests inside the room — they remain private to room members and never appear on the public Prayer Wall.',
          'Intercede for fellow room members by tapping "Pray", and mark requests as answered when God responds.',
          'Room creators and admins can edit room details or remove a room anytime from the room menu.',
        ],
      ),
      GuideItem(
        title: 'Health+: Plant-Based Recipes & Natural Remedies',
        description:
            'Explore authentic Nigerian plant-based nutrition, cooking guides, and therapeutic lifestyle remedies.',
        icon: Icons.health_and_safety_rounded,
        color: const Color(0xFF16A34A),
        steps: [
          'Open Health+ from the bottom navigation bar or More menu.',
          'Browse 100% plant-based recipes crafted from accessible Nigerian ingredients with prep times and nutritional highlights.',
          'Tap on any recipe card to view step-by-step cooking instructions, ingredient lists, and bookmark for offline kitchen use.',
          'Explore the Natural Remedies tab for evidence-based lifestyle treatments and herbal therapies for common ailments.',
          'Tap "Submit Recipe" to share your favorite wholesome plant-based creation with the nationwide community.',
        ],
      ),
      GuideItem(
        title: 'Bible Reader & Indigenous Translations',
        description:
            'Read the Scriptures offline with KJV, NIV, ASV, and full Yoruba, Igbo, and Hausa translations.',
        icon: Icons.menu_book_rounded,
        color: const Color(0xFF8B5CF6),
        steps: [
          'Open the Bible Reader from the Study tab or Home quick actions.',
          'Tap the translation selector at the top to toggle between English (KJV, NIV, ASV, NASB, NKJV), Yoruba (Bibeli Mimo), Igbo (Bible Nso), or Hausa (Littafi Mai Tsarki).',
          'Swipe left or right or use the navigation buttons at the bottom to flip between chapters smoothly.',
          'Tap any verse to open options: highlight in custom colors, bookmark, copy, or share.',
          'Tap the Speaker icon on any chapter or verse to listen with built-in Text-To-Speech while on the move.',
        ],
      ),
      GuideItem(
        title: 'Instant Word Memory Game: Voice, Gaps & Reference',
        description:
            'Memorize Scripture with Voice Recitation, customizable Fill-in-the-Gaps, Reference Challenges, Meditation Preview, My Verse Pack, and 16 Curated Topical Bundles.',
        icon: Icons.sports_esports_rounded,
        color: const Color(0xFFD97706),
        steps: [
          'Open the Bible Game from the Study tab or Home quick actions, and choose your preferred Bible version (KJV, NKJV, NIV, ASV, etc.) — validation strictly matches the wording of the translation you pick.',
          'Select one of 3 Game Modes at the top: Voice (recite from memory), Fill Gaps (type missing words), or Ref (identify the Scripture reference).',
          'Voice Recitation: Tap the microphone and recite the passage aloud word-for-word. After 3 failed attempts, tap the card to unlock the 3D Correction Flip (-2 pts) with Word-by-Word Verse Analysis (green = accurate, amber = missed, red = extra).',
          'Fill Gaps: Type the missing words and track your live "X / Y right" progress bar. As you complete each blank during a pass, exact matches turn green and lock while wrong answers turn red and lock for the rest of that pass (you finish the remaining blanks and submit). On Attempts 1 & 2, all blanks clear for a clean next retry; on Attempt 3, Hint & Word-by-Word Verse Analysis (-2 pts) unlocks. Customize how many words are hidden (15% Easy, 30% Standard, 60% Hard, up to 100% Master) in Bible Game Hub -> Settings.',
          'Reference Challenge (Ref): Read or listen to the displayed Scripture and choose between "Arrange Reference" (tap Book and Number tiles to build the reference) or "Read & Type Reference" (type the exact reference). After 3 failed attempts, unlock Reveal Reference & Analysis (-2 pts).',
          'Meditation Preview (Optional): In Bible Game Hub -> Settings, enable Meditation Preview (10s, 15s, 20s, or 30s) to view and listen (TTS) to each passage with Pause, +10s, and Skip controls before Voice or Fill Gaps starts.',
          'My Verse Pack & 16 Curated Bundles: Open the Bible Game Hub -> "My Pack" to add custom single verses or multi-verse ranges offline, or open "Bundles" to activate any of the 16 curated topical bundles (160 Scriptures), add extra passages under any bundle, or create your own Custom Bundles. Switch your Active Verse Source between ALIVE Default Pool, My Verse Pack, My Verse Bundles, or Combined.',
          'Offline-First Sync & 7 Game Badges: Earn flying-star score bursts as you master passages and tap the top score bar (or Hub -> Badges) to track all 7 Game Badges (Quiz Rookie, Perfect Score, Bible Trivia Master, Mindful Meditator, Verse Pack Builder, Bundle Explorer, and Bible Game Champion). All data works 100% offline and syncs automatically to your account in the background when online.',
          'Stay Consistent with Streak Reminders & Daily Verse Widget: Enable "Bible Game Streak Reminder" under Notification Settings for a daily evening nudge, and add the resizable ALIVE Daily Verse Widget to your phone\'s Home Screen (touch & hold empty Home Screen space -> Widgets -> ALIVE Nigeria -> drag & resize; touch & hold -> Remove to remove anytime).',
        ],
      ),
      GuideItem(
        title: 'Interactive Lessons & Audio Podcasts',
        description:
            'Topic-by-topic doctrinal Bible studies with reflection quizzes and streaming sermon podcasts.',
        icon: Icons.school_rounded,
        color: const Color(0xFF0284C7),
        steps: [
          'Open Interactive Lessons under the Study tab.',
          'Select a study track (Sanctuary, Prophecy, Stewardship, or Personal Evangelism).',
          'Read through each lesson module, answer interactive reflection questions, and review scriptural references.',
          'Track your track completion percentage and earn study completion badges.',
          'Switch to Podcasts to stream or download audio sermons, health lectures, and mission updates with background audio.',
        ],
      ),
      GuideItem(
        title: 'Gospel Tracts: Interactive Reader & Mission Print',
        description:
            'Read evangelistic literature interactively, answer reflection points, and download PDFs for print.',
        icon: Icons.library_books_rounded,
        color: const Color(0xFFEA580C),
        steps: [
          'Open Tracts from the Study menu or More drawer.',
          'Tap on any gospel tract to launch the interactive reader with reflection questions.',
          'Read page by page and type in answers to personal reflection questions.',
          'Tap the PDF icon at the top to view and download the full-color publication layout.',
          'Share softcopy links directly with seekers, or donate towards physical tract printing for campus and rural outreach.',
        ],
      ),
      GuideItem(
        title: 'Giving, Fund Split & Non-Monetary Gifts',
        description:
            'Support specific ministry funds via Paystack or donate physical items like books and vehicles.',
        icon: Icons.favorite_rounded,
        color: const Color(0xFF059669),
        steps: [
          'Open the Donate screen from the Home screen or navigation bar.',
          'Select your preferred fund designation (General Ministry, Tract Production, Missions, etc.) or specify custom split ratios.',
          'If donating physical assets (vehicles, laptops, books, medical tools), tap "Non-Monetary Gifts" to submit the donation form.',
          'Complete monetary donations securely via Paystack using debit card, bank transfer, or USSD.',
          'Review your personal giving history and track fund impact updates directly on the screen.',
        ],
      ),
      GuideItem(
        title: 'Chapter Community, Roles & Organization',
        description:
            'Connect with local chapter members, participate in group chats, and tag leadership.',
        icon: Icons.groups_2_rounded,
        color: const Color(0xFF4F46E5),
        steps: [
          'Navigate to Chapters to locate and join your nearest campus or city chapter (pending Admin/Coordinator approval).',
          'Once approved, you gain full access to chapter activities, assigned tasks, group chats, and official announcements.',
          'Use role tags in discussions (@coordinator, @leadership) to direct urgent questions to officers.',
          'Coordinators and Admins can create chapter activities and assign tasks to members directly in the Chapters screen.',
        ],
      ),
      GuideItem(
        title: 'Submitting Reports & Member Evangelism',
        description:
            'How to submit Chapter/Leadership reports and log personal evangelism & Bible study activities.',
        icon: Icons.assignment_turned_in_rounded,
        color: const Color(0xFF0EA5E9),
        steps: [
          'Chapter Report: Inside My Chapters, tap "Submit Report" to send an operational or outreach report to your Chapter Coordinator or assigned Director. You stay on My Chapters after submitting or cancelling, and have 15 seconds to tap UNDO if needed.',
          'Leadership Reports (Coordinators, Directors, Executives & BOD): Open the More menu and tap "Leadership Reports" to review reports in your tier, compile upward reports, or delete/undo your own submissions.',
          'Discipleship Tracker: Log personal evangelism contacts, Bible studies, prayer points, and spiritual growth stages (Prospect -> Contact -> Discipleship -> Baptized -> Discipler), and dispatch periodic discipleship reports with 15-second UNDO support.',
          'Interactive Lessons: Complete structured doctrinal and devotional study guides under Study -> Interactive Lessons to track your personal study progress and earn milestones.',
        ],
      ),
    ];

    return LayoutFixUtils.safeColumn(
      padding: ResponsiveUtils.getResponsivePadding(context),
      children: [
        Text(
          translate('user_guides'),
          style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.bold,
              ),
        ),
        SizedBox(height: ResponsiveUtils.getResponsiveSpacing(context, 16)),
        ...guides.map((guide) => _buildGuideItem(context, guide)),
      ],
    );
  }

  Widget _buildGuideItem(BuildContext context, GuideItem guide) {
    return CustomCard(
      margin: EdgeInsets.only(
          bottom: ResponsiveUtils.getResponsiveSpacing(context, 12)),
      child: Material(
        type: MaterialType.transparency,
        child: ListTile(
          leading: CircleAvatar(
            backgroundColor: guide.color.withValues(alpha: 0.12),
            child: Icon(
              guide.icon,
              color: guide.color,
              size: ResponsiveUtils.getResponsiveIconSize(context, 24),
            ),
          ),
          title: Text(
            guide.title,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
          ),
          subtitle: Text(
            guide.description,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          trailing: Icon(
            Icons.arrow_forward_ios,
            size: ResponsiveUtils.getResponsiveIconSize(context, 16),
          ),
          onTap: () {
            _openGuideViewer(context, guide);
          },
        ),
      ),
    );
  }

  Widget _buildContactTab(
      BuildContext context, String Function(String) translate) {
    final theme = Theme.of(context);
    return LayoutFixUtils.safeColumn(
      padding: ResponsiveUtils.getResponsivePadding(context),
      children: [
        // Contact Header
        Container(
          width: double.infinity,
          padding: ResponsiveUtils.getResponsivePadding(context),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [
                theme.colorScheme.primaryContainer,
                theme.colorScheme.surface,
              ],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: theme.colorScheme.outlineVariant),
          ),
          child: Column(
            children: [
              Icon(
                Icons.support_agent,
                size: ResponsiveUtils.getResponsiveIconSize(context, 48),
                color: Theme.of(context).colorScheme.primary,
              ),
              SizedBox(
                  height: ResponsiveUtils.getResponsiveSpacing(context, 16)),
              Text(
                translate('need_help'),
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
              ),
              SizedBox(
                  height: ResponsiveUtils.getResponsiveSpacing(context, 8)),
              Text(
                translate('contact_us_message'),
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ],
          ),
        ),
        SizedBox(height: ResponsiveUtils.getResponsiveSpacing(context, 24)),
        // Single row of clickable contact icons
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            _buildContactIconCard(
              context,
              icon: Icons.email_rounded,
              title: 'Email',
              onTap: () => _launchEmail(_supportEmail),
            ),
            _buildContactIconCard(
              context,
              icon: Icons.phone_rounded,
              title: 'Phone',
              onTap: () => _launchPhone(_supportPhone),
            ),
            _buildContactIconCard(
              context,
              icon: Icons.language_rounded,
              title: 'Website',
              onTap: () => _launchWebsite(_supportWebsite),
            ),
          ],
        ),
        SizedBox(height: ResponsiveUtils.getResponsiveSpacing(context, 24)),
        // Office Hours
        CustomCard(
          child: Padding(
            padding: ResponsiveUtils.getResponsivePadding(context),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  translate('office_hours'),
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                ),
                SizedBox(
                    height: ResponsiveUtils.getResponsiveSpacing(context, 12)),
                _buildOfficeHour(
                    context, translate('sunday_thursday'), _officeHoursSunThu),
                _buildOfficeHour(
                    context, translate('friday'), _officeHoursFri),
                _buildOfficeHour(
                    context,
                    translate('saturday'),
                    _officeHoursSat ?? translate('closed')),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildContactIconCard(
    BuildContext context, {
    required IconData icon,
    required String title,
    String subtitle = '',
    required VoidCallback onTap,
  }) {
    final theme = Theme.of(context);
    return Expanded(
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 4),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 8),
            decoration: BoxDecoration(
              color: theme.colorScheme.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: theme.colorScheme.outlineVariant.withValues(alpha: 0.6),
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircleAvatar(
                  radius: 22,
                  backgroundColor: theme.colorScheme.primaryContainer,
                  child: Icon(
                    icon,
                    color: theme.colorScheme.primary,
                    size: 22,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  title,
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 10,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildOfficeHour(BuildContext context, String day, String hours) {
    return Padding(
      padding: EdgeInsets.symmetric(
        vertical: ResponsiveUtils.getResponsiveSpacing(context, 4),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(day, style: Theme.of(context).textTheme.bodyMedium),
          Text(
            hours,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
          ),
        ],
      ),
    );
  }

  Widget _buildFeedbackTab(
      BuildContext context, String Function(String) translate) {
    final theme = Theme.of(context);
    final rawDesc = translate('feedback_message_desc');
    final feedbackDesc = (rawDesc.isEmpty ||
            rawDesc.toLowerCase().contains('feedback message desc') ||
            rawDesc == 'feedback_message_desc')
        ? 'Share your thoughts, report a bug, or suggest a feature to help us improve.'
        : rawDesc;

    return LayoutFixUtils.safeColumn(
      padding: ResponsiveUtils.getResponsivePadding(context),
      children: [
        // Smart Compact User Feedback Header + Category Filter Pills
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: theme.colorScheme.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: theme.colorScheme.outlineVariant),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      Icons.feedback_outlined,
                      size: 20,
                      color: theme.colorScheme.primary,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          translate('we_value_feedback'),
                          style: theme.textTheme.bodyLarge?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          feedbackDesc,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _buildFeedbackTypeChip(context, translate('general'), 'General'),
                    const SizedBox(width: 8),
                    _buildFeedbackTypeChip(
                        context, translate('bug_report'), 'Bug Report'),
                    const SizedBox(width: 8),
                    _buildFeedbackTypeChip(
                        context, translate('feature_request'), 'Feature Request'),
                    const SizedBox(width: 8),
                    _buildFeedbackTypeChip(context, translate('other'), 'Other'),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        // Email Input
        TextField(
          controller: _feedbackControllers[0],
          decoration: InputDecoration(
            labelText: translate('your_email'),
            hintText: 'name@example.com',
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          keyboardType: TextInputType.emailAddress,
        ),
        SizedBox(height: ResponsiveUtils.getResponsiveSpacing(context, 16)),
        // Message Input
        TextField(
          controller: _feedbackControllers[1],
          decoration: InputDecoration(
            labelText: translate('feedback_message'),
            hintText: translate('describe_feedback'),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          maxLines: 5,
          maxLength: 500,
        ),
        SizedBox(height: ResponsiveUtils.getResponsiveSpacing(context, 24)),
        // Submit Button
        SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            onPressed: () => _submitFeedback(
              context,
              _feedbackControllers[1].text,
              _feedbackControllers[0].text,
              _selectedFeedbackType,
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.primary,
              foregroundColor: Theme.of(context).colorScheme.onPrimary,
              padding: EdgeInsets.symmetric(
                vertical: ResponsiveUtils.getResponsiveSpacing(context, 16),
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: Text(
              translate('submit_feedback'),
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    fontSize:
                        ResponsiveUtils.getResponsiveFontSize(context, 16),
                    fontWeight: FontWeight.w600,
                    color: Theme.of(context).colorScheme.onPrimary,
                  ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildFeedbackTypeChip(
      BuildContext context, String label, String value) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isSelected = _selectedFeedbackType == value;
    return InkWell(
      onTap: () => setState(() => _selectedFeedbackType = value),
      borderRadius: BorderRadius.circular(999),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: isSelected
              ? cs.primary.withValues(alpha: 0.15)
              : cs.surfaceContainerHighest.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: isSelected ? cs.primary : cs.outlineVariant,
            width: isSelected ? 1.4 : 1.0,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isSelected
                    ? cs.primary
                    : cs.onSurface.withValues(alpha: 0.35),
              ),
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: theme.textTheme.labelMedium?.copyWith(
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                color: isSelected ? cs.primary : cs.onSurface,
                fontSize: 12,
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _openGuideViewer(BuildContext context, GuideItem guide) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        return SafeArea(
          top: true,
          child: Align(
            alignment: Alignment.bottomCenter,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: 640,
                maxHeight: MediaQuery.of(ctx).size.height * 0.88,
              ),
              child: Container(
                decoration: BoxDecoration(
                  color: theme.scaffoldBackgroundColor,
                  borderRadius:
                      const BorderRadius.vertical(top: Radius.circular(24)),
                ),
                child: Column(
                  children: [
                    Center(
                      child: Container(
                        width: 44,
                        height: 5,
                        margin: const EdgeInsets.only(top: 12, bottom: 8),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.onSurface.withValues(alpha: 0.3),
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.all(20),
                      child: Row(
                        children: [
                          CircleAvatar(
                            backgroundColor: guide.color.withValues(alpha: 0.15),
                            radius: 24,
                            child: Icon(guide.icon, color: guide.color, size: 28),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  guide.title,
                                  style: theme.textTheme.titleLarge?.copyWith(
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                Text(
                                  guide.description,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.close),
                            onPressed: () => Navigator.pop(ctx),
                          ),
                        ],
                      ),
                    ),
                    const Divider(height: 1),
                    Expanded(
                      child: ListView.separated(
                        padding: const EdgeInsets.all(20),
                        itemCount: guide.steps.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 16),
                        itemBuilder: (ctx, index) {
                          return Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: theme.colorScheme.surface,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: theme.colorScheme.outlineVariant
                                    .withValues(alpha: 0.5),
                              ),
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                CircleAvatar(
                                  radius: 14,
                                  backgroundColor: guide.color,
                                  child: Text(
                                    '${index + 1}',
                                    style: TextStyle(
                                      color: guide.color.computeLuminance() > 0.5
                                          ? const Color(0xFF0D1520)
                                          : Colors.white,
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Text(
                                    guide.steps[index],
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      height: 1.5,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  void _launchEmail(String email) async {
    final Uri emailUri = Uri(
      scheme: 'mailto',
      path: email,
      query: 'subject=ALIVE Nigeria App Support',
    );
    if (await canLaunchUrl(emailUri)) {
      await launchUrl(emailUri);
    }
  }

  Future<void> _launchPhone(String phone) async {
    final Uri phoneUri = Uri(scheme: 'tel', path: phone);
    if (await canLaunchUrl(phoneUri)) {
      await launchUrl(phoneUri);
    }
  }

  Future<void> _launchWebsite(String url) async {
    final Uri webUri = Uri.parse(url);
    if (await canLaunchUrl(webUri)) {
      await launchUrl(webUri, mode: LaunchMode.externalApplication);
    }
  }

  void _submitFeedback(
      BuildContext context, String message, String email, String type) {
    if (message.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter your feedback message')),
      );
      return;
    }

    // Here you would typically send the feedback to your backend
    // For now, we'll just show a success message
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: const Text(
            'Thank you for your feedback! We will review it shortly.'),
        backgroundColor: Theme.of(context).colorScheme.tertiary,
      ),
    );

    // Clear the form
    for (var controller in _feedbackControllers) {
      controller.clear();
    }
    setState(() {
      _selectedFeedbackType = 'General';
    });
  }
}

class FAQItem {
  final String question;
  final String answer;
  final String category;

  FAQItem({
    required this.question,
    required this.answer,
    required this.category,
  });
}

class GuideItem {
  final String title;
  final String description;
  final IconData icon;
  final Color color;
  final List<String> steps;

  GuideItem({
    required this.title,
    required this.description,
    required this.icon,
    required this.color,
    this.steps = const [],
  });
}
