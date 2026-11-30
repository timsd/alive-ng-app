/// Layer 2 Localized Built-In Content Catalog (`en`, `yo`, `ig`, `ha`).
///
/// Centralizes authentic translations for structured in-app content that is
/// larger than short UI labels:
/// - Onboarding slides
/// - All 16 Curated Bible Game Verse Bundles & Categories
/// - Achievement / Badge titles, descriptions & category names
/// - Help & Support FAQ categories & localized guide titles/summaries
class LocalizedContentCatalog {
  LocalizedContentCatalog._();

  static String _norm(String code) {
    final c = code.toLowerCase().trim();
    return {'en', 'yo', 'ig', 'ha'}.contains(c) ? c : 'en';
  }

  /// Localized onboarding steps matching `OnboardingScreen`.
  static List<Map<String, String>> onboardingSteps(String languageCode) {
    switch (_norm(languageCode)) {
      case 'yo':
        return const [
          {
            'title': 'Káàbọ̀ sí ALIVE Nigeria',
            'body':
                'Darapọ̀ mọ́ ẹgbẹ́ wa tí ó wà ní ìṣọ̀kan nínú Àdúrà, Ìkẹ́kọ̀ọ́ Bíbélì, Iṣẹ́ Ìránṣẹ́ àti Ìlera Pípé.',
          },
          {
            'title': 'Ìwé Ìwàásù Ìhìnrere',
            'body':
                'Ṣé o nílò ìwé ìwàásù? Gba àwọn ìwé ìwàásù tí ó ṣetán láti gbà sílẹ̀, tẹ̀ jáde, tàbí pín pẹ̀lú àwọn ọ̀rẹ́ rẹ.',
          },
          {
            'title': 'Àwọn Ipa àti Ètò Ẹgbẹ́',
            'body':
                'A ṣètò wa láti sìn! Láti ọ̀dọ̀ àwọn Ọmọ Ẹgbẹ́ àti Olùdarí Ẹ̀ka dé àwọn Olùtọ́jú àti Ìgbìmọ̀ Olùdarí, gbogbo ipa ṣe pàtàkì.',
          },
          {
            'title': 'Àdúrà àti Ìfọ̀rọ̀wérọ̀',
            'body':
                'Wà ní ìsopọ̀ pẹ̀lú àwọn ará. Darapọ̀ mọ́ ìfọ̀rọ̀wérọ̀ ẹ̀ka, gbàdúrà papọ̀, kí o sì pín ẹ̀rí rẹ.',
          },
          {
            'title': 'Àwọn Ọmọdé àti Ìkọ́mọ-ẹ̀yìn',
            'body':
                'Dàgbà nínú Kírísítì nípasẹ̀ ẹ̀kọ́ ìkọ́mọ-ẹ̀yìn, pọ́ọ̀dkáàsì, ìtàn Bíbélì àwọn ọmọdé àti Eré Bíbélì.',
          },
        ];
      case 'ig':
        return const [
          {
            'title': 'Nnọọ na ALIVE Nigeria',
            'body':
                'Sonyere obodo anyị jikọtara ọnụ n\'Ekpere, Ọmụmụ Baịbụl, Ozi Ọma na Ahụike Zuru Oke.',
          },
          {
            'title': 'Traktị Mgbasa Oziọma',
            'body':
                'Ị chọrọ traktị oziọma? Nweta ọbá akwụkwọ traktị dị njikere ibudata, ibipụta ma ọ bụ kesaa ozugbo.',
          },
          {
            'title': 'Ọrụ & Nhazi Otu',
            'body':
                'E haziri anyị ije ozi! Site na Ndị Otu na Ndị Ndú Òtù ruo Ndị Nhazi na Ndị Isi, ọrụ ọ bụla dị mkpa.',
          },
          {
            'title': 'Ekpere & Nkata',
            'body':
                'Nọgide na njikọ. Sonye na nkata òtù, kpee ekpere ọnụ ozugbo, ma kesaa àmà dị ike gị.',
          },
          {
            'title': 'Ụmụaka & Ịbụ Ndị Na-eso Ụzọ',
            'body':
                'Too n\'ime Kraịst site na nkuzi mmekọrịta, pọdkastị, akụkọ Baịbụl ụmụaka na Egwuregwu Baịbụl.',
          },
        ];
      case 'ha':
        return const [
          {
            'title': 'Barka da Zuwa ALIVE Nigeria',
            'body':
                'Shiga cikin al\'ummarmu da ke haɗe cikin Addu\'a, Nazarin Baibul, Aikin Bishara da Cikakkiyar Lafiya.',
          },
          {
            'title': 'Warƙoƙin Yaɗa Bishara',
            'body':
                'Kuna buƙatar warƙoƙin bishara? Sami ɗakin karatu na warƙoƙi masu sauƙin saukewa, bugawa ko rabawa.',
          },
          {
            'title': 'Ayyuka da Tsarin Ƙungiya',
            'body':
                'An tsara mu don yin hidima! Daga Membobi da Shugabannin Reshe zuwa Masu Gudanarwa, kowa yana da muhimmanci.',
          },
          {
            'title': 'Addu\'a da Tattaunawa',
            'body':
                'Kasance a haɗe. Shiga tattaunawar reshe, yi addu\'a tare kuma ka raba shaidarka da al\'umma.',
          },
          {
            'title': 'Yara da Koyarwar Almajiranci',
            'body':
                'Girma cikin Almasihu ta hanyar darussan almajiranci, kwasfan fayiloli, labaran Baibul na yara da Wasannin Baibul.',
          },
        ];
      case 'en':
      default:
        return const [
          {
            'title': 'Welcome to ALIVE Nigeria',
            'body':
                'Join our vibrant community united in deep Prayer, Scripture Study, Campus & Global Missions, and Wholistic Health.',
          },
          {
            'title': 'Evangelism Tracts',
            'body':
                'In need of evangelism tracts? Access an uplifting library of gospel tracts ready for outreach. Easy to download and print for field evangelism, or share instantly in softcopy with friends and seekers.',
          },
          {
            'title': 'Roles & Organization',
            'body':
                'We are organized to serve! From dedicated Members and Chapter Leaders to Coordinators, Directors, and BODs, every role is vital.',
          },
          {
            'title': 'Praying & Chatting',
            'body':
                'Stay deeply connected. Tag members, join chapter chats, pray together instantly, and share your powerful testimonies with the community.',
          },
          {
            'title': 'Kids & Discipleship',
            'body':
                'Grow in Christ through interactive discipleship lessons, audio podcasts, and children’s mission adventures with illustrated Bible stories, memory verses and Games for both kids and adults.',
          },
        ];
    }
  }

  /// Localized Curated Verse Bundle category label.
  static String bundleCategory(String englishCategory, String languageCode) {
    final code = _norm(languageCode);
    if (code == 'en') return englishCategory;
    const map = <String, Map<String, String>>{
      'All': {'yo': 'Gbogbo', 'ig': 'Niile', 'ha': 'Duka'},
      'Faith': {'yo': 'Ìgbàgbọ́', 'ig': 'Okwukwe', 'ha': 'Bangaskiya'},
      'Gospel': {'yo': 'Ìhìnrere', 'ig': 'Oziọma', 'ha': 'Bishara'},
      'Guidance': {'yo': 'Ìtọ́sọ́nà', 'ig': 'Nduzi', 'ha': 'Shiriya'},
      'Prayer': {'yo': 'Àdúrà', 'ig': 'Ekpere', 'ha': 'Addu\'a'},
      'Family': {'yo': 'Ìdílé', 'ig': 'Ezinụlọ', 'ha': 'Iyali'},
      'Character': {'yo': 'Ìwà', 'ig': 'Àgwà', 'ha': 'Halaye'},
      'Giving': {'yo': 'Ìfúnni', 'ig': 'Inye Onyinye', 'ha': 'Bayarwa'},
      'Peace': {'yo': 'Àlàáfíà', 'ig': 'Udo', 'ha': 'Salama'},
      'Wisdom': {'yo': 'Ọgbọ́n', 'ig': 'Amamihe', 'ha': 'Hikima'},
      'Mission': {'yo': 'Iṣẹ́ Ìránṣẹ́', 'ig': 'Ozi Ọma', 'ha': 'Bishara'},
    };
    return map[englishCategory]?[code] ?? englishCategory;
  }

  /// Localized title & description for any of the 16 curated bundles by ID.
  static ({String title, String description}) bundleCopy({
    required String bundleId,
    required String fallbackTitle,
    required String fallbackDescription,
    required String languageCode,
  }) {
    final code = _norm(languageCode);
    if (code == 'en') {
      return (title: fallbackTitle, description: fallbackDescription);
    }
    const bundles = <String, Map<String, (String, String)>>{
      'bundle_faith': {
        'yo': ('Ìpìlẹ̀ Ìgbàgbọ́', 'Àwọn ìlérí pàtàkì láti mú ìgbẹ́kẹ̀lé rẹ nínú Ọlọ́run le.'),
        'ig': ('Ntọala Okwukwe', 'Nkwa ndị dị mkpa iji mee ka ntụkwasị obi gị na Chineke sie ike.'),
        'ha': ('Tushen Bangaskiya', 'Alƙawura masu ƙarfafa dogaronka ga Allah kullum.'),
      },
      'bundle_gospel': {
        'yo': ('Ìhìnrere & Ọ̀nà Róòmù', 'Àwọn ẹsẹ ìgbàlà pàtàkì fún ìdàgbàsókè àti ìwàásù.'),
        'ig': ('Oziọma & Ụzọ Ndị Rom', 'Amaokwu nzọpụta dị mkpa maka onwe na izisa oziọma.'),
        'ha': ('Bishara & Hanyar Romawa', 'Muhimman ayoyin ceto don gina kai da yaɗa bishara.'),
      },
      'bundle_prayer': {
        'yo': ('Agbára Àdúrà', 'Àwọn ẹsẹ Bíbélì tí ó ń fún àdúrà lágbára.'),
        'ig': ('Ike Ekpere', 'Amaokwu na-akpali ekpere siri ike na nke na-adịgide adịgide.'),
        'ha': ('Ƙarfin Addu\'a', 'Ayoyin da ke ƙarfafa addu\'a mai tsayin daka.'),
      },
      'bundle_guidance': {
        'yo': ('Ìtọ́sọ́nà Ọlọ́run & Olùṣọ́-Àgùntàn Rere', 'Àwọn ẹsẹ nípa ìtọ́jú, ààbò àti ìtọ́sọ́nà Ọlọ́run.'),
        'ig': ('Nduzi Chineke & Onye Ọzụzụ Atụrụ Ọma', 'Amaokwu gbasara nlekọta, nchebe na nduzi Chineke.'),
        'ha': ('Shiriyar Allah & Makiyayi Nagari', 'Ayoyi game da kulawa, kariya da jagorancin Allah.'),
      },
      'bundle_marriage': {
        'yo': ('Ìgbéyàwó & Ìfẹ́ Májẹ̀mú', 'Ètò Ọlọ́run fún ìfẹ́, ìṣọ̀kan àti ìgbéyàwó aláyọ̀.'),
        'ig': ('Alụmdi na Nwunye & Ịhụnanya Ọgbụgba Ndụ', 'Atụmatụ Chineke maka ịhụnanya, ịdị n\'otu na alụmdi na nwunye.'),
        'ha': ('Aure & Ƙaunar Alkawari', 'Tsarin Allah don ƙauna, haɗin kai da zaman aure mai albarka.'),
      },
      'bundle_manhood': {
        'yo': ('Ọkùnrin Nínú Bíbélì', 'Ìgboyà, agbára, ìdarí ìránṣẹ́ àti ìwà mímọ́ fún àwọn ọkùnrin.'),
        'ig': ('Ịbụ Nwoke N\'ụzọ Baịbụl', 'Obi ike, ike, nduzi ohu na ịdị ọcha maka ndị ikom.'),
        'ha': ('Zamantakewar Maza a Baibul', 'Ƙarfin hali, jagoranci na hidima da tsarki ga maza.'),
      },
      'bundle_womanhood': {
        'yo': ('Obìnrin Nínú Bíbélì', 'Oore-ọ̀fẹ́, ọgbọ́n, agbára àti ẹwà inú fún àwọn obìnrin Ọlọ́run.'),
        'ig': ('Ịbụ Nwaanyị N\'ụzọ Baịbụl', 'Amara, amamihe, ike na mma dị n\'ime maka ndị inyom.'),
        'ha': ('Zamantakewar Mata a Baibul', 'Alheri, hikima, ƙarfi da kyan zuciya ga mata masu tsoron Allah.'),
      },
      'bundle_youth': {
        'yo': ('Ọ̀dọ́ & Ìwà Mímọ́', 'Ìdúróṣinṣin àti gbígbé ìgbésí ayé ìdí fún Kírísítì ní ìgbà èwe.'),
        'ig': ('Ndị Ntorobịa & Ịdị Ọcha', 'Iguzo n\'eziokwu na ibi ndụ nwere nzube nye Kraịst.'),
        'ha': ('Matasa & Tsarki', 'Tsayawa da ƙarfi da rayuwa mai manufa don Almasihu.'),
      },
      'bundle_parenting': {
        'yo': ('Ìtọ́jú Ọmọ & Ilé', 'Ọgbọ́n Bíbélì láti tọ́ àwọn ọmọ dàgbà nínú ìbẹ̀rù Olúwa.'),
        'ig': ('Ịzụlite Ụmụ & Ezinụlọ', 'Amamihe Baịbụl n\'ịzụlite ụmụaka n\'ụzọ Onyenwe anyị.'),
        'ha': ('Tarbiyyar Yara & Gida', 'Hikimar Baibul don renon yara cikin tsoron Ubangiji.'),
      },
      'bundle_peace': {
        'yo': ('Àlàáfíà, Ìtùnú & Ìwòsàn', 'Àwọn ìlérí ìfọ̀kànbalẹ̀ nígbà ìdààmú àti ìpọ́njú.'),
        'ig': ('Udo, Nkasi Obi & Ọgwụgwọ', 'Nkwa nke udo na ike n\'oge nsogbu na nchekasị.'),
        'ha': ('Salama, Ta\'aziyya & Warkarwa', 'Alƙawuran kwanciyar hankali da ƙarfi a lokacin damuwa.'),
      },
      'bundle_wisdom': {
        'yo': ('Ọgbọ́n & Ìpinnu', 'Ìmọ̀lẹ̀ Bíbélì láti yan ọ̀nà títọ́ ní ojoojúmọ́.'),
        'ig': ('Amamihe & Mkpebi', 'Ìhè Baịbụl maka ime mkpebi ziri ezi kwa ụbọchị.'),
        'ha': ('Hikima & Yanke Shawara', 'Hasken Baibul don yanke shawara mai kyau kullum.'),
      },
      'bundle_giving': {
        'yo': ('Ìfúnni & Ìtọ́jú Ohun Ọlọ́run', 'Ìbùkún ọkàn ọ̀làwọ́ àti ìṣòótọ́ nínú ìdámẹ́wàá àti ọrẹ.'),
        'ig': ('Inye Onyinye & Nlekọta', 'Ngọzi nke obi mmesapụ aka na ikwesị ntụkwasị obi.'),
        'ha': ('Bayarwa & Rikon Amana', 'Albarkar zuciya mai karimci da aminci a bayarwa.'),
      },
      'bundle_comfort': {
        'yo': ('Ìtùnú & Ìṣírí', 'Agbára àti ìrètí fún àkókò ìdánwò àti ìdúró.'),
        'ig': ('Nkasi Obi & Agbamume', 'Ike na olileanya n\'oge ndagwurugwu na ọnwụnwa.'),
        'ha': ('Ta\'aziyya & Ƙarfafawa', 'Ƙarfi da bege a lokacin gwaji da jiran Allah.'),
      },
      'bundle_mission': {
        'yo': ('Àṣẹ Ńlá & Iṣẹ́ Ìránṣẹ́', 'Ìpè Kírísítì láti lọ sí gbogbo ayé kí a sì sọ wọ́n di ọmọ-ẹ̀yìn.'),
        'ig': ('Nnukwu Ozi & Mgbasa Oziọma', 'Òkù Kraịst ịga n\'ụwa niile mee ndị na-eso ụzọ.'),
        'ha': ('Babban Umarni & Aikin Bishara', 'Kiran Almasihu don zuwa duniya duka da yin almajirai.'),
      },
      'bundle_character': {
        'yo': ('Èso Ẹ̀mí & Ìwà Kírísítì', 'Ìfẹ́, ayọ̀, àlàáfíà, sùúrù àti ìwà pẹ̀lẹ́ nínú ìgbésí ayé ojoojúmọ́.'),
        'ig': ('Mkpụrụ nke Mmụọ & Àgwà Kraịst', 'Ịhụnanya, ọṅụ, udo, ndidi na ịdị nwayọọ kwa ụbọchị.'),
        'ha': ('\'Ya\'yan Ruhu & Halin Almasihu', 'Ƙauna, farin ciki, salama, haƙuri da tawali\'u kullum.'),
      },
      'bundle_sermon_mount': {
        'yo': ('Ìwàásù Lórí Òkè', 'Àwọn ẹ̀kọ́ ìjọba ọ̀run láti ẹnu Jésù Kírísítì.'),
        'ig': ('Ozizi N\'elu Ugwu', 'Ntọala ozizi alaeze sitere n\'ọnụ Jizọs.'),
        'ha': ('Huɗuba a Kan Dutse', 'Koyarwar mulkin sama daga bakin Yesu Almasihu.'),
      },
      'bundle_youth_leadership': {
        'yo': ('Ọ̀dọ́ & Ìdarí Ìjọba Ọlọ́run', 'Àwọn ẹsẹ fún àwọn ọ̀dọ́ ALIVE tí ń rìn nínú ìdí Ọlọ́run.'),
        'ig': ('Ndị Ntorobịa & Nduzi Alaeze', 'Amaokwu maka ndị ntorobịa ALIVE na-eje ije n\'ebumnuche.'),
        'ha': ('Matasa & Jagorancin Mulkin Allah', 'Ayoyi ga matasan ALIVE masu tafiya cikin manufa.'),
      },
    };
    final pair = bundles[bundleId]?[code];
    if (pair == null) {
      return (title: fallbackTitle, description: fallbackDescription);
    }
    return (title: pair.$1, description: pair.$2);
  }

  /// Localized achievement category label.
  static String achievementCategory(String enumName, String languageCode) {
    final code = _norm(languageCode);
    if (code == 'en') {
      return switch (enumName) {
        'study' => 'Study',
        'prayer' => 'Prayer',
        'giving' => 'Giving',
        'outreach' => 'Outreach',
        'game' => 'Bible Game',
        _ => enumName,
      };
    }
    const map = <String, Map<String, String>>{
      'study': {'yo': 'Ìkẹ́kọ̀ọ́', 'ig': 'Ọmụmụ', 'ha': 'Nazari'},
      'prayer': {'yo': 'Àdúrà', 'ig': 'Ekpere', 'ha': 'Addu\'a'},
      'giving': {'yo': 'Ìfúnni', 'ig': 'Onyinye', 'ha': 'Bayarwa'},
      'outreach': {'yo': 'Ìwàásù', 'ig': 'Ozi Ọma', 'ha': 'Bishara'},
      'game': {'yo': 'Eré Bíbélì', 'ig': 'Egwuregwu Baịbụl', 'ha': 'Wasannin Baibul'},
    };
    return map[enumName]?[code] ?? enumName;
  }

  /// Localized Achievement/Badge title & description by ID.
  static ({String title, String description}) achievementCopy({
    required String id,
    required String fallbackTitle,
    required String fallbackDescription,
    required String languageCode,
  }) {
    final code = _norm(languageCode);
    if (code == 'en') {
      return (title: fallbackTitle, description: fallbackDescription);
    }
    const map = <String, Map<String, (String, String)>>{
      'study_first': {
        'yo': ('Ìgbésẹ̀ Àkọ́kọ́', 'Parí ìkẹ́kọ̀ọ́ àkọ́kọ́ rẹ'),
        'ig': ('Nzọụkwụ Mbụ', 'Mechaa ọmụmụ mbụ gị'),
        'ha': ('Matakin Farko', 'Kammala zaman nazarinka na farko'),
      },
      'study_five': {
        'yo': ('Olùwá Ìmọ̀', 'Parí ìkẹ́kọ̀ọ́ márùn-ún'),
        'ig': ('Onye Na-achọ Ihe Ọmụma', 'Mechaa ọmụmụ ise'),
        'ha': ('Mai Neman Ilimi', 'Kammala zaman nazari biyar'),
      },
      'study_twenty': {
        'yo': ('Ọ̀mọ̀wé Aláfarajìn', 'Parí ìkẹ́kọ̀ọ́ ogún'),
        'ig': ('Ọkàmmụta Raara Onwe Ya Nye', 'Mechaa ọmụmụ iri abụọ'),
        'ha': ('Malami Mai Himma', 'Kammala zaman nazari ashirin'),
      },
      'study_fifty': {
        'yo': ('Ọ̀gá Bíbélì', 'Parí ìkẹ́kọ̀ọ́ àádọ́ta'),
        'ig': ('Ọkachamara Baịbụl', 'Mechaa ọmụmụ iri ise'),
        'ha': ('Gwarzon Baibul', 'Kammala zaman nazari hamsin'),
      },
      'prayer_first': {
        'yo': ('Olùgbàdúrà Àkọ́kọ́', 'Kọ àdúrà àkọ́kọ́ rẹ sílẹ̀'),
        'ig': ('Onye Agha Ekpere Mbụ', 'Dekọọ ekpere mbụ gị'),
        'ha': ('Mai Addu\'a na Farko', 'Rubuta addu\'arka ta farko'),
      },
      'prayer_ten': {
        'yo': ('Olùbẹ̀bẹ̀ Olóòótọ́', 'Kọ àdúrà mẹ́wàá sílẹ̀'),
        'ig': ('Onye Mkpe Ekpere Kwesịrị Ntụkwasị Obi', 'Dekọọ ekpere iri'),
        'ha': ('Mai Rokon Allah Mai Amana', 'Rubuta addu\'o\'i goma'),
      },
      'prayer_fifty': {
        'yo': ('Aṣíwájú Àdúrà', 'Kọ àdúrà àádọ́ta sílẹ̀'),
        'ig': ('Onye Mmeri Ekpere', 'Dekọọ ekpere iri ise'),
        'ha': ('Gwarzon Addu\'a', 'Rubuta addu\'o\'i hamsin'),
      },
      'prayer_hundred': {
        'yo': ('Akọni Àdúrà', 'Kọ àdúrà ọgọ́rùn-ún sílẹ̀'),
        'ig': ('Nnukwu Dike Ekpere', 'Dekọọ ekpere otu narị'),
        'ha': ('Babban Jarumin Addu\'a', 'Rubuta addu\'o\'i ɗari'),
      },
      'giving_first': {
        'yo': ('Àkọ́so', 'Ṣe ìfúnni àkọ́kọ́ rẹ'),
        'ig': ('Mkpụrụ Mbụ', 'Nye onyinye mbụ gị'),
        'ha': ('Nuna na Farko', 'Bayar da gudummawarka ta farko'),
      },
      'giving_five': {
        'yo': ('Ọkàn Ọ̀làwọ́', 'Ṣe ìfúnni márùn-ún'),
        'ig': ('Obi Mmesapụ Aka', 'Nye onyinye ise'),
        'ha': ('Zuciya Mai Karimci', 'Bayar da gudummawa sau biyar'),
      },
      'giving_monthly': {
        'yo': ('Olùfúnni Olóòótọ́', 'Ṣètò ìfúnni oṣooṣù'),
        'ig': ('Onye Inye Onyinye Kwesịrị Ntụkwasị Obi', 'Tọọ onyinye kwa ọnwa'),
        'ha': ('Mai Bayarwa Mai Amana', 'Saita gudummawar wata-wata'),
      },
      'outreach_share': {
        'yo': ('Tan Ọ̀rọ̀ Kálẹ̀', 'Pín àkóónú ní ìgbà márùn-ún'),
        'ig': ('Gbasa Okwu Ahụ', 'Kesaa ozi ugboro ise'),
        'ha': ('Yaɗa Kalmar Allah', 'Raba abun ciki sau biyar'),
      },
      'outreach_invite': {
        'yo': ('Pe Ọ̀rẹ́ Kan', 'Pe ẹnìkan láti darapọ̀ mọ́ ALIVE'),
        'ig': ('Kpọọ Enyi', 'Kpọọ mmadụ ka ọ sonyere ALIVE'),
        'ha': ('Gayyaci Aboki', 'Gayyaci wani ya shiga ALIVE'),
      },
      'outreach_testimony': {
        'yo': ('Pín Ìtàn Rẹ', 'Fi ẹ̀rí kan ránṣẹ́'),
        'ig': ('Kesaa Akụkọ Gị', 'Ziga àmà gị'),
        'ha': ('Raba Labarinka', 'Aika shaida guda'),
      },
      'game_first': {
        'yo': ('Olùbẹ̀rẹ̀ Eré Bíbélì', 'Parí ìdánwò tàbí ẹsẹ àkọ́kọ́ rẹ'),
        'ig': ('Onye Mmalite Egwuregwu', 'Mechaa ajụjụ ma ọ bụ amaokwu mbụ gị'),
        'ha': ('Mai Fara Wasan Baibul', 'Kammala gwajin ko ayar farko'),
      },
      'game_perfect': {
        'yo': ('Àmì Pípé 100%', 'Gba 100% nínú ìdánwò tàbí ẹsẹ Bíbélì'),
        'ig': ('Akara Zuru Oke 100%', 'Nweta 100% n\'egwuregwu ma ọ bụ amaokwu'),
        'ha': ('Cikakken Maki 100%', 'Sami kashi 100% a wasan ko aya'),
      },
      'game_ten': {
        'yo': ('Ọ̀gá Eré Bíbélì', 'Parí ìdánwò tàbí ẹsẹ mẹ́wàá'),
        'ig': ('Ọkachamara Egwuregwu Baịbụl', 'Mechaa amaokwu ma ọ bụ ajụjụ iri'),
        'ha': ('Gwarzon Wasannin Baibul', 'Kammala gwaje-gwaje ko ayoyi goma'),
      },
      'game_meditator': {
        'yo': ('Olùṣàṣàrò', 'Parí ẹsẹ márùn-ún pẹ̀lú Àyẹ̀wò Ìṣàṣàrò'),
        'ig': ('Onye Ntụgharị Uche', 'Mechaa amaokwu ise site na Nlele Ntụgharị Uche'),
        'ha': ('Mai Tunani', 'Kammala ayoyi biyar da Duba Tunani'),
      },
    };
    final pair = map[id]?[code];
    if (pair == null) {
      return (title: fallbackTitle, description: fallbackDescription);
    }
    return (title: pair.$1, description: pair.$2);
  }

  /// Localized FAQ category label for Help & Support.
  static String helpCategory(String englishCategory, String languageCode) {
    final code = _norm(languageCode);
    if (code == 'en') return englishCategory;
    const map = <String, Map<String, String>>{
      'All': {'yo': 'Gbogbo', 'ig': 'Niile', 'ha': 'Duka'},
      'General': {'yo': 'Gbogbogbòò', 'ig': 'N\'ozuzu', 'ha': 'Gabaɗaya'},
      'Account': {'yo': 'Àkọọ́lẹ̀', 'ig': 'Akaụntụ', 'ha': 'Asusu'},
      'Bible Game': {'yo': 'Eré Bíbélì', 'ig': 'Egwuregwu Baịbụl', 'ha': 'Wasannin Baibul'},
      'Bible & Study': {'yo': 'Bíbélì & Ìkẹ́kọ̀ọ́', 'ig': 'Baịbụl & Ọmụmụ', 'ha': 'Baibul & Nazari'},
      'Prayer': {'yo': 'Àdúrà', 'ig': 'Ekpere', 'ha': 'Addu\'a'},
      'Health': {'yo': 'Ìlera', 'ig': 'Ahụike', 'ha': 'Lafiya'},
      'Giving': {'yo': 'Ìfúnni', 'ig': 'Onyinye', 'ha': 'Gudummawa'},
      'Chapters': {'yo': 'Àwọn Ẹ̀ka', 'ig': 'Òtù', 'ha': 'Rassan'},
      'ALIVE Meet': {'yo': 'Ìpàdé ALIVE', 'ig': 'Nzukọ ALIVE', 'ha': 'Taron ALIVE'},
      'Notifications': {'yo': 'Ìfitónilétí', 'ig': 'Ngosi', 'ha': 'Sanarwa'},
    };
    return map[englishCategory]?[code] ?? englishCategory;
  }
}
