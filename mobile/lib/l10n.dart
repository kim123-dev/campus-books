import 'package:flutter/foundation.dart';

import 'local_prefs.dart';

/// 지원 언어: 웹(static/i18n/)과 동일한 3개 언어.
enum AppLang {
  ko('ko', '한국어'),
  en('en', 'English'),
  zh('zh-CN', '简体中文');

  const AppLang(this.code, this.label);
  final String code;
  final String label;

  static AppLang fromCode(String? code) => switch (code) {
        'en' => AppLang.en,
        'zh-CN' => AppLang.zh,
        _ => AppLang.ko,
      };
}

/// 앱 전역 언어 상태. 변경 시 기기 로컬 저장소에 저장하고 화면을 즉시 다시 그린다.
class LocaleController extends ValueNotifier<AppLang> {
  LocaleController(this._store, [super.initial = AppLang.ko]);

  static const _storageKey = 'campus_books.lang.v1';
  final KeyValueStore _store;

  Future<void> load() async {
    final saved = await _store.read(_storageKey);
    if (saved != null) value = AppLang.fromCode(saved);
  }

  Future<void> setLang(AppLang next) async {
    if (value == next) return;
    value = next;
    await _store.write(_storageKey, next.code);
  }
}

/// 화면 주요 문구 3개 국어 번역 사전.
String tr(AppLang lang, String key) {
  final map = switch (lang) {
    AppLang.ko => _ko,
    AppLang.en => _en,
    AppLang.zh => _zh,
  };
  return map[key] ?? _ko[key] ?? key;
}

const _ko = <String, String>{
  // 하단 탭
  'tab.home': '홈',
  'tab.wishlist': '찜',
  'wishlist.title': '찜한 글',
  'wishlist.empty_title': '찜한 교재가 없습니다',
  'wishlist.empty_body': '마음에 드는 교재의 하트를 눌러 모아보세요.',
  'tab.write': '글쓰기',
  'tab.messages': '쪽지',
  'tab.me': '내 정보',
  // 홈
  'home.search_hint': '교재명, 과목명',
  'home.filter': '필터',
  'home.include_sold': '판매 완료 글도 보기',
  'home.my_school': '우리 학교만 보기',
  'home.free_only': '무료 나눔만',
  'home.recent_posts': '최근 본 교재',
  'home.empty_title': '아직 올라온 글이 없습니다',
  'home.search_empty_title': '검색 결과가 없습니다',
  // 상태
  'status.ON_SALE': '판매 중',
  'status.RESERVED': '예약 중',
  'status.SOLD': '판매 완료',
  'price.free': '무료 나눔',
  // 쪽지함
  'inbox.title': '쪽지함',
  'inbox.count_prefix': '대화방 ',
  'inbox.count_suffix': '개',
  'inbox.role_buyer': '문의한 글',
  'inbox.role_seller': '받은 문의',
  'inbox.empty_title': '아직 주고받은 쪽지가 없습니다',
  'inbox.delete': '쪽지 삭제 (나가기)',
  'inbox.search_hint': '상대 닉네임 또는 교재명 검색',
  'inbox.unread_only': '안 읽은 대화만',
  'inbox.filtered_empty_title': '조건에 맞는 대화가 없습니다',
  'inbox.filtered_empty_body': '검색어나 안 읽은 대화 필터를 변경해 보세요.',
  'inbox.reset_filters': '필터 초기화',
  'detail.similar_title': '비슷한 교재',
  // 내 정보
  'me.title': '내 정보',
  'me.logout': '로그아웃',
  'me.logout_confirm_body': '정말 로그아웃하시겠습니까?',
  'me.cancel': '취소',
  'me.theme': '화면 테마',
  'me.theme_system': '시스템',
  'me.theme_light': '라이트',
  'me.theme_dark': '다크',
  'me.lang': '언어',
  'me.my_posts': '내 글',
  'me.wishlist': '찜한 글',
  'me.campus_verify': '재학생 인증',
  'me.edit_nickname': '닉네임 변경',
  'me.edit_school': '학교 변경',
  'me.edit_password': '비밀번호 변경',
  'me.edit_question': '본인 확인 질문',
  'me.blocks': '차단 목록',
  'me.book_alerts': '찾는 교재 알림',
  'me.admin': '관리자 페이지',
  'me.withdraw': '회원 탈퇴',
  // 로그인
  'login.title': '로그인',
  'login.email': '학교 이메일',
  'login.password': '비밀번호',
  'login.submit': '로그인',
  'login.forgot': '비밀번호를 잊으셨나요?',
  'login.signup': '처음이신가요? 회원가입',
  'login.browse': '로그인 없이 둘러보기',
  'login.or': '또는',
  'login.kakao': '카카오로 계속하기',
  'login.google': 'Google로 계속하기',
  // 상세·알림·글쓰기
  'post.title': '판매글',
  'post.edit': '수정',
  'post.bump': '끌올',
  'post.change_status': '상태 변경',
  'post.revert_sale': '판매 중으로 되돌리기',
  'alerts.title': '알림',
  'alerts.read_all': '모두 읽음',
  'alerts.manage': '조건 관리',
  'write.title': '교재 팔기',
};

const _en = <String, String>{
  // Tabs
  'tab.home': 'Home',
  'tab.wishlist': 'Wishlist',
  'wishlist.title': 'Wishlist',
  'wishlist.empty_title': 'No wishlisted textbooks',
  'wishlist.empty_body': 'Tap the heart icon on textbooks you like.',
  'tab.write': 'Sell',
  'tab.messages': 'Messages',
  'tab.me': 'My Page',
  // Home
  'home.search_hint': 'Book title, course',
  'home.filter': 'Filter',
  'home.include_sold': 'Include sold listings',
  'home.my_school': 'My school only',
  'home.free_only': 'Free only',
  'home.recent_posts': 'Recently viewed',
  'home.empty_title': 'No listings yet',
  'home.search_empty_title': 'No search results',
  // Status
  'status.ON_SALE': 'For sale',
  'status.RESERVED': 'Reserved',
  'status.SOLD': 'Sold',
  'price.free': 'Free',
  // Inbox
  'inbox.title': 'Messages',
  'inbox.count_prefix': '',
  'inbox.count_suffix': ' conversations',
  'inbox.role_buyer': 'Buying',
  'inbox.role_seller': 'Selling',
  'inbox.empty_title': 'No messages yet',
  'inbox.delete': 'Delete chat (Leave)',
  'inbox.search_hint': 'Search partner or textbook',
  'inbox.unread_only': 'Unread only',
  'inbox.filtered_empty_title': 'No matching conversations',
  'inbox.filtered_empty_body': 'Try changing your search or unread filter.',
  'inbox.reset_filters': 'Reset filters',
  'detail.similar_title': 'Similar textbooks',
  // Me
  'me.title': 'My Page',
  'me.logout': 'Log out',
  'me.logout_confirm_body': 'Are you sure you want to log out?',
  'me.cancel': 'Cancel',
  'me.theme': 'Theme',
  'me.theme_system': 'System',
  'me.theme_light': 'Light',
  'me.theme_dark': 'Dark',
  'me.lang': 'Language',
  'me.my_posts': 'My Posts',
  'me.wishlist': 'Wishlist',
  'me.campus_verify': 'Campus Verify',
  'me.edit_nickname': 'Nickname',
  'me.edit_school': 'School',
  'me.edit_password': 'Password',
  'me.edit_question': 'Security Q',
  'me.blocks': 'Blocked',
  'me.book_alerts': 'Book Alerts',
  'me.admin': 'Admin Panel',
  'me.withdraw': 'Delete Account',
  // Login
  'login.title': 'Log in',
  'login.email': 'School email',
  'login.password': 'Password',
  'login.submit': 'Log in',
  'login.forgot': 'Forgot password?',
  'login.signup': 'New here? Sign up',
  'login.browse': 'Browse without login',
  'login.or': 'or',
  'login.kakao': 'Continue with Kakao',
  'login.google': 'Continue with Google',
  // Detail, Alerts, Sell
  'post.title': 'Listing',
  'post.edit': 'Edit',
  'post.bump': 'Bump',
  'post.change_status': 'Status',
  'post.revert_sale': 'Mark For Sale',
  'alerts.title': 'Alerts',
  'alerts.read_all': 'Read all',
  'alerts.manage': 'Keywords',
  'write.title': 'Sell a Book',
};

const _zh = <String, String>{
  // 底部标签
  'tab.home': '首页',
  'tab.wishlist': '收藏',
  'wishlist.title': '收藏列表',
  'wishlist.empty_title': '还没有收藏的教材',
  'wishlist.empty_body': '点击心形图标收藏感兴趣的教材。',
  'tab.write': '发布',
  'tab.messages': '私信',
  'tab.me': '我的',
  // 首页
  'home.search_hint': '教材名、课程名',
  'home.filter': '筛选',
  'home.include_sold': '显示已售出帖子',
  'home.my_school': '仅看本校',
  'home.free_only': '仅看免费赠送',
  'home.recent_posts': '最近浏览',
  'home.empty_title': '暂无发布内容',
  'home.search_empty_title': '没有找到相关结果',
  // 状态
  'status.ON_SALE': '在售',
  'status.RESERVED': '已预订',
  'status.SOLD': '已售出',
  'price.free': '免费赠送',
  // 私信
  'inbox.title': '私信箱',
  'inbox.count_prefix': '共 ',
  'inbox.count_suffix': ' 个对话',
  'inbox.role_buyer': '咨询的教材',
  'inbox.role_seller': '收到的咨询',
  'inbox.empty_title': '还没有私信记录',
  'inbox.delete': '删除对话 (退出)',
  'inbox.search_hint': '搜索对方昵称或教材名',
  'inbox.unread_only': '仅看未读',
  'inbox.filtered_empty_title': '没有符合条件的对话',
  'inbox.filtered_empty_body': '请尝试修改搜索词或取消未读筛选。',
  'inbox.reset_filters': '重置筛选',
  'detail.similar_title': '相似教材推荐',
  // 我的
  'me.title': '我的信息',
  'me.logout': '退出登录',
  'me.logout_confirm_body': '确定要退出登录吗？',
  'me.cancel': '取消',
  'me.theme': '主题模式',
  'me.theme_system': '跟随系统',
  'me.theme_light': '浅色',
  'me.theme_dark': '深色',
  'me.lang': '语言',
  'me.my_posts': '我的帖子',
  'me.wishlist': '收藏夹',
  'me.campus_verify': '在校生认证',
  'me.edit_nickname': '修改昵称',
  'me.edit_school': '修改学校',
  'me.edit_password': '修改密码',
  'me.edit_question': '密保问题',
  'me.blocks': '拉黑列表',
  'me.book_alerts': '教材提醒',
  'me.admin': '管理后台',
  'me.withdraw': '注销账号',
  // 登录
  'login.title': '登录',
  'login.email': '学校邮箱',
  'login.password': '密码',
  'login.submit': '登录',
  'login.forgot': '忘记密码？',
  'login.signup': '还没有账号？注册',
  'login.browse': '暂不登录，先逛逛',
  'login.or': '或',
  'login.kakao': '使用 Kakao 登录',
  'login.google': '使用 Google 登录',
  // 详情·提醒·发布
  'post.title': '教材详情',
  'post.edit': '编辑',
  'post.bump': '顶帖',
  'post.change_status': '改状态',
  'post.revert_sale': '恢复在售',
  'alerts.title': '通知',
  'alerts.read_all': '全部已读',
  'alerts.manage': '关键词管理',
  'write.title': '发布教材',
};
