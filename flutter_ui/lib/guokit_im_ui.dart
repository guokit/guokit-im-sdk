/// guokit IM Flutter UI 组件：会话列表、聊天页与输入框，通讯录、资料卡、群资料与隐私页，消息搜索与客服会话，跟随宿主主题、可换皮。
///
/// 依赖 Flutter SDK `guokit_im`：宿主创建并登录 `GuokitIm`，再用 [GuokitImUi] 包住页面。
library;

export 'src/callbacks.dart';
export 'src/chat/chat_page.dart';
export 'src/contacts/add_friend_page.dart' show ImAddFriendPage;
export 'src/contacts/contacts_page.dart' show ImContactsPage;
export 'src/contacts/new_friends_page.dart' show ImNewFriendsPage;
export 'src/contacts/privacy_page.dart' show ImPrivacyPage;
export 'src/contacts/user_card_page.dart' show ImUserCardPage;
export 'src/conversation_list/conversation_list_page.dart';
export 'src/group/group_info_page.dart' show ImGroupInfoPage;
export 'src/conversation_list/conversation_tile.dart' show ImConversationTile, conversationTitle;
export 'src/more_item.dart';
export 'src/search/search_page.dart' show ImSearchPage;
export 'src/scope.dart' show GuokitImUi, ImUiScopeData, ImMessageBuilder, ImMessageMenuBuilder;
export 'src/strings.dart';
export 'src/theme.dart';
export 'src/widgets/avatar.dart';
export 'src/widgets/group_avatar.dart' show ImGroupAvatar;
