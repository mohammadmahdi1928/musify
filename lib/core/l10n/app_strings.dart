import 'package:flutter/material.dart';

class AppStrings {
  const AppStrings(this.isPersian);

  final bool isPersian;

  String t(String en, String fa) => isPersian ? fa : en;

  // Navigation
  String get navHome => t('Home', 'خانه');
  String get navSearch => t('Search', 'جستجو');
  String get navLibrary => t('Library', 'کتابخانه');
  String get navSettings => t('Settings', 'تنظیمات');

  // Common actions
  String get cancel => t('Cancel', 'انصراف');
  String get create => t('Create', 'ساختن');
  String get createAndAdd => t('Create & Add', 'ساخت و افزودن');
  String get retry => t('Retry', 'تلاش مجدد');
  String get close => t('Close', 'بستن');
  String get dismiss => t('Dismiss', 'بستن');
  String get checkAgain => t('Check again', 'بررسی مجدد');

  // Network & YouTube status banners
  String get youtubeBotBlockedBanner => t(
        'YouTube restricted this VPN IP — switch your VPN server or sign in to YouTube in Settings.',
        'یوتیوب IP فعلی VPN شما را محدود کرده — سرور VPN را عوض کنید یا در تنظیمات وارد اکانت یوتیوب شوید.',
      );

  // Player & Now Playing
  String get nowPlaying => t('Now Playing', 'در حال پخش');
  String get switchSource => t('Switch source', 'تغییر منبع');
  String get lyrics => t('Lyrics', 'متن آهنگ');
  String get upNext => t('Up next', 'صف پخش');
  String get sleepTimer => t('Sleep timer', 'تایمر خواب');
  String get addToQueue => t('Add to queue', 'افزودن به صف پخش');
  String get addToPlaylist => t('Add to Spotify playlist', 'افزودن به فهرست پخش اسپاتیفای');
  String get chooseStreamSource => t('Choose stream source', 'انتخاب منبع پخش');
  String get findingAudioSource => t('Finding best audio source...', 'در حال یافتن بهترین منبع صوتی...');
  String get playbackErrorRetry => t('Playback error: tap to retry', 'خطای پخش: برای تلاش مجدد لمس کنید');
  String get noTrackSelected => t('No track selected.', 'آهنگی انتخاب نشده است.');
  String get signInForLikes => t(
        'Sign in to Spotify to save tracks to your Liked Songs.',
        'برای ذخیره در آهنگ‌هایی که پسندیده‌اید وارد اسپاتیفای شوید.',
      );

  // Lyrics sheet
  String get loadingLyrics => t('Loading lyrics...', 'در حال دریافت متن آهنگ...');
  String get noLyricsFound => t('No lyrics found for this track', 'متن این آهنگ پیدا نشد');
  String get checkedLyricsSources => t(
        'Checked Spotify and LRCLIB.',
        'در اسپاتیفای و LRCLIB جستجو شد.',
      );
  String get instrumentalTrack => t('Instrumental track', 'آهنگ بی‌کلام');
  String get syncedBadge => t('Synced', 'هماهنگ');
  String get tapLineToSeek => t('Tap any line to jump', 'برای پرش روی هر خط بزنید');

  // Library & Playlists
  String get yourLibrary => t('Your Library', 'کتابخانه شما');
  String get newSpotifyPlaylist => t('New Spotify playlist', 'فهرست پخش جدید اسپاتیفای');
  String get playlistName => t('Playlist name', 'نام فهرست پخش');
  String get descriptionOptional => t('Description (optional)', 'توضیحات (اختیاری)');
  String get createAndSyncSubtitle => t(
        'Create and sync directly to Spotify',
        'ساخت و همگام‌سازی مستقیم با اسپاتیفای',
      );
  String get filterAll => t('All', 'همه');
  String get filterCreated => t('Created by you', 'فهرست‌های پخش شما');
  String get filterSaved => t('Saved playlists', 'فهرست‌های پخش ذخیره‌شده');
  String get filterLiked => t('Liked Songs', 'آهنگ‌هایی که پسندیده‌اید');
  String get filterAlbums => t('Albums', 'آلبوم‌ها');
  String get filterArtists => t('Artists', 'هنرمندان');
  String get loadingLibrary => t(
        'Loading your Spotify playlists and saved library...',
        'در حال بارگذاری فهرست‌های پخش و کتابخانه شما...',
      );
  String get signInLibraryTitle => t(
        'Sign in to view your Spotify Library',
        'برای مشاهده کتابخانه وارد اسپاتیفای شوید',
      );
  String get goToConnect => t('Go to Connect', 'اتصال به اسپاتیفای');

  // Search
  String get searchHint => t(
        'Search songs, artists, albums, or playlists...',
        'جستجوی آهنگ، هنرمند، آلبوم یا فهرست پخش...',
      );
  String get directStreams => t('Direct Streams', 'پخش مستقیم');
  String get allSources => t('All sources', 'همه منابع');
  String get recentSearches => t('Recent searches', 'موارد اخیر');
  String get clear => t('Clear', 'پاک کردن');
  String get tracks => t('Tracks', 'آهنگ‌ها');
  String get playlists => t('Playlists', 'فهرست‌های پخش');

  // Home
  String get goodMorning => t('Good morning', 'صبح بخیر');
  String get goodAfternoon => t('Good afternoon', 'عصر بخیر');
  String get goodEvening => t('Good evening', 'شب بخیر');
  String get welcomeToMusify => t('Welcome to Musify', 'خوش آمدید به Musify');

  String localizeHomeTitle(String raw) {
    if (!isPersian) return raw;
    if (raw.startsWith('Made for ')) {
      final name = raw.substring('Made for '.length);
      return 'ساخته‌شده برای $name';
    }
    return switch (raw) {
      'Jump back in' => 'ادامه گوش دادن',
      'Quick picks' => 'انتخاب‌های سریع',
      'Suggested playlists from your taste' => 'فهرست‌های پخش پیشنهادی مطابق سلیقه شما',
      'Spotify Featured' => 'پیشنهادهای اسپاتیفای',
      'Recently played' => 'اخیراً پخش‌شده',
      'Your top artists' => 'هنرمندان برتر شما',
      'On repeat lately' => 'پرتکرارهای اخیر شما',
      'New releases' => 'تازه‌منتشرشده‌ها',
      'Your saved albums' => 'آلبوم‌های ذخیره‌شده شما',
      'Popular playlists' => 'فهرست‌های پخش پرطرفدار',
      'Made For You' => 'ساخته‌شده برای شما',
      'Daily Mixes' => 'میکس‌های روزانه',
      _ => raw,
    };
  }

  String localizeHomeSubtitle(String raw) {
    if (!isPersian) return raw;
    return switch (raw) {
      'From your personalized Spotify mixes' => 'از میکس‌های شخصی‌سازی‌شده اسپاتیفای شما',
      'Last played on your Spotify account' => 'آخرین موارد پخش‌شده در حساب اسپاتیفای شما',
      'Updated from tracks you listen to and shared with Spotify' =>
        'به‌روزرسانی‌شده بر اساس آهنگ‌هایی که گوش می‌دهید',
      'Built from your saved Daily Mixes and top Spotify artists' =>
        'ساخته‌شده بر اساس میکس‌های روزانه و هنرمندان برتر شما',
      'Stream full tracks directly or via fallback sources' =>
        'پخش کامل آهنگ‌ها به‌صورت مستقیم یا از منابع جایگزین',
      'Your most played Spotify tracks' => 'پرشنیده‌ترین آهنگ‌های شما در اسپاتیفای',
      'Spotify Home' => 'صفحه اصلی اسپاتیفای',
      _ => raw,
    };
  }

  String trackCountLabel(int count) =>
      isPersian ? '$count آهنگ' : '$count tracks';

  String byOwner(String owner) => isPersian ? 'از $owner' : 'By $owner';

  String addedToQueue(String title) =>
      isPersian ? '«$title» به صف پخش اضافه شد' : 'Added "$title" to queue';

  // Settings
  String get account => t('Spotify Account (Free or Premium)', 'حساب اسپاتیفای (رایگان یا پرمیوم)');
  String get accountSubtitle => t(
        'Connect any free Spotify account via Spotify Web session. No Developer Client ID or Premium subscription needed.',
        'هر حساب رایگان اسپاتیفای را از طریق وب متصل کنید. نیازی به اشتراک پرمیوم یا کلید توسعه‌دهنده نیست.',
      );
  String get signInWithSpotify => t('Sign in with Spotify', 'ورود با اسپاتیفای');
  String get switchSpotifyAccount => t('Switch Spotify account', 'تغییر حساب اسپاتیفای');
  String get signOut => t('Sign out', 'خروج از حساب');
  String get appearance => t('Appearance', 'ظاهر برنامه');
  String get language => t('Language', 'زبان');
  String get languageSubtitle => t(
        'Choose language (changes apply immediately)',
        'انتخاب زبان - تغییرات بلافاصله اعمال می‌شوند',
      );
  String get themeSystem => t('System', 'سیستم');
  String get themeLight => t('Light', 'روشن');
  String get themeDark => t('Dark', 'تیره');
  String get playbackAndSources => t('Playback & Stream Sources', 'پخش و منابع صوتی');
  String get dataSaverTitle => t('Data Saver mode', 'حالت کم‌مصرف اینترنت');
  String get dataSaverSubtitle => t(
        'Cancels background downloads when skipping tracks and waits until 20s before track end to prefetch the next song.',
        'هنگام رد کردن آهنگ دانلود پس‌زمینه را متوقف می‌کند و پیش‌بارگذاری آهنگ بعدی را به ۲۰ ثانیه پایانی موکول می‌کند.',
      );
  String get preferConnectTitle => t('Prefer Spotify Connect', 'اولویت پخش با Spotify Connect');
  String get shareTasteTitle => t(
        'Share listening taste with Spotify',
        'اشتراک سلیقه شنیداری با اسپاتیفای',
      );
  String get cacheAndStorage => t('Cache & Storage', 'حافظه پنهان');
  String get clearStreamCache => t('Clear stream match cache', 'پاک کردن کش منابع پخش');
}

extension AppStringsContext on BuildContext {
  AppStrings get l10n {
    final locale = Localizations.maybeLocaleOf(this);
    return AppStrings(locale?.languageCode == 'fa');
  }
}
