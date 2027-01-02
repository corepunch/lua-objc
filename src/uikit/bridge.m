#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <Security/Security.h>
#import <QuartzCore/QuartzCore.h>
#import <SceneKit/SceneKit.h>
#import <GameController/GameController.h>
#import <CoreText/CoreText.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#include <lua.h>
#include <lualib.h>
#include <lauxlib.h>

static char kDocumentPickerDelegateKey;
static const NSUInteger kTextImportMaxBytes = 128 * 1024;
static const NSUInteger kTextImportMaxFiles = 4;
static char kAxisKey;
static char kWindowCloseKey;
static char kTextFieldDelegateKey;
static char kTextEditorDelegateKey;
static char kFlexibleKey;
static char kTableSourceKey;
static char kCallbackKey;
static char kResizeObserverKey;
static char kPaddingKey;
static char kHitTestingDisabledKey;
static char kPaddingHorizontalKey;
static char kPaddingLeadingKey;
static char kPaddingTrailingKey;
static char kPaddingVerticalKey;
static char kPaddingTopKey;
static char kPaddingBottomKey;
static char kAlignmentKey;
static char kFixedWidthKey;
static char kFixedHeightKey;
static char kMinWidthKey;
static char kMinHeightKey;
static char kReservesSpaceKey;
static char kMaxWidthKey;
static char kMaxHeightKey;
static char kSpacingKey;
static char kFlowMaxRowsKey;
static char kTrailingMaxWidthFractionKey;
static char kFlowOverflowKey;
static char kFlexGrowKey;
static char kFlexShrinkKey;
static char kFlexBasisKey;
static char kFillWidthKey;
static char kFillHeightKey;
static char kFitDiameterKey;
static char kUnitScaleKey;
static char kUnitFontKey;
static char kFixedSizeKey;
static char kCornerRadiusKey;
static char kIgnoresSafeAreaKey;
static char kSafeAreaPaddingKey;
static char kHostSafeAreaTopKey;
static char kHostSafeAreaBottomKey;
static char kSafeAreaInsetBottomKey;
static char kMinimumBottomInsetKey;
static char kKeyboardBottomInsetKey;
static char kMatchBottomHorizontalInsetKey;
static char kHorizontalInsetKey;
static char kNavigationBarHiddenKey;
static char kKeyboardToolbarKey;
static char kKeyboardToolbarSuppressedKey;
static char kImageLayoutSizeKey;
static char kScrollContentKey;
static char kScrollOverlayAccessoryKey;
static char kScrollAnchorKey;
static char kScrollOnKeyboardKey;
static char kButtonContentKey;
static char kVisualEffectContentKey;
static char kContainerRelativeWidthKey;
static char kScrollTargetDelegateKey;
/* SceneView (shared/scene_view.m): see the AppKit constants in main.m. */
static const NSInteger kSceneFramesPerSecond = 60;
static const CGFloat kSceneFieldOfView = 45.0;
static const CGFloat kSceneNearPlane = 0.1;
static const CGFloat kSceneFarPlane = 500.0;
static const CGFloat kSceneLightIntensity = 1000.0;
static const CGFloat kSceneShadowRadius = 4.0;
static const NSUInteger kSceneShadowSamples = 16;
static const CGFloat kSceneShadowMapSize = 2048.0;
static const CGFloat kSceneShadowOpacity = 0.35;
static const CGFloat kSceneShadowBias = 1.0;
static const CGFloat kSceneShadowScale = 1.0;
static const CGFloat kSceneShadowNearPlane = 1.0;
static const CGFloat kSceneShadowFarPlane = 100.0;
static const NSTimeInterval kSceneTransitionDuration = 0.3;
static const CGFloat kSceneTransitionPopScale = 1.6;
static const CGFloat kSceneTransitionRise = 1.0;
static const CGFloat kSceneTransitionOvershoot = 1.70158;
static const NSTimeInterval kSceneBobPeriod = 1.6;
/* A finger drags this many points before it is a swipe and not a tap. */
static const CGFloat kSceneSwipeDistance = 24.0;
static const CGFloat kVideoPlayerIdealHeight = 240.0;
static const CGFloat kMovieOutputShortEdge = 1080;
static const CGFloat kVideoCursorWidth = 3.0;
static const CGFloat kVideoCursorOutline = 0.5;
static const CGFloat kVideoTrimHandleWidth = 18.0;
static const CGFloat kVideoTrimHandleIcon = 9.0;
static const CGFloat kVideoTrimHitWidth = 44.0;
static const CGFloat kVideoTrimBorder = 2.0;
static const CGFloat kVideoTrimCorner = 5.0;
static const CGFloat kVideoTrimFramePixels = 160.0;
static const NSUInteger kVideoTrimFrameCount = 8;
static const double kVideoTrimMinimumSeconds = 0.1;
static const CGFloat kVideoThumbnailPixels = 336.0;
static const CGFloat kImageMaxWidth = 400.0;
static const CGFloat kMenuSymbolPointSize = 17.0;
static const CGFloat kMenuArtworkPointSize = 20.0;
static const CGFloat kCurveLineWidth = 2.0;
static const CGFloat kTableCurveLineWidth = 1.5;
static const CGFloat kTableCurveHeight = 28.0;
static const CGFloat kTableCurveWidth = 64.0;
static const CGFloat kTableTrailingWidth = 88.0;
static const CGFloat kTableTrailingHeight = 44.0;
static const CGFloat kSidebarSelectionRadius = 12.0;
static const NSDirectionalEdgeInsets kSidebarSelectionInsets = {2, 8, 2, 8};
static const CGFloat kTableFixedRowMargin = 2.0;
static const CGFloat kTableTrailingSpacing = 8.0;
static const CGFloat kTableTrailingMinimumScale = 0.7;
static const CGFloat kSearchFieldMinimumHeight = 48.0;
/* Widest proposal for a navigation bar title or custom bar-item view. */
static const CGFloat kNavigationTitleMaxWidth = 240.0;
static const CGFloat kStackSpacing = 8.0;
static const CGFloat kHostLayoutEdgeTolerance = 1.0;
static const CGFloat kArcFullCircleDegrees = 359.0;
static const CGFloat kSeparatorThickness = 1.0;
/* Points per millisecond past which a released drag advances a whole card. */
static const CGFloat kScrollTargetFlickVelocity = 0.2;
/* Space between a paragraph's figure and the text wrapping beside it, and
 * the number of lines the figure spans when the template does not say. */
static const NSUInteger kParagraphMenuPageActions = 3;
static const CGFloat kParagraphTapHapticIntensity = 0.75;
/* Space between independent items in a page's keyboard toolbar. */
static const CGFloat kKeyboardToolbarSpacing = 8.0;
/* The preview screen is an iPhone 16 display in points, so apps are laid
 * out at the size and corner curve they will have on the phone. */
static const CGFloat kPreviewWidth = 393.0;
static const CGFloat kPreviewHeight = 852.0;
static const CGFloat kPreviewBezel = 10.0;
static const CGFloat kPreviewScreenRadius = 55.0;
static const CGFloat kPreviewMargin = 8.0;
static const CGFloat kPreviewTrimWidth = 2.0;
/* The device's side buttons stand proud of the body by this depth. Each is
 * placed on an iPhone 16's edges in body points from the top: on the left
 * the Action button and the volume pair, on the right the side button and
 * Camera Control. The device artwork is scaled with the stage, so they keep
 * their place on the frame at any zoom. */
static const CGFloat kPreviewButtonDepth = 3.0;
static const CGFloat kPreviewButtonRadius = 1.5;
typedef struct { BOOL trailing; CGFloat top, length; } LuaPreviewButton;
static const LuaPreviewButton kPreviewButtons[] = {
	{NO, 150, 32}, {NO, 215, 62}, {NO, 292, 62},
	{YES, 240, 98}, {YES, 560, 58},
};
/* In dark mode a black body would merge with a black app; a graphite body
 * keeps the device outline, as dark device mockups draw it. */
static const CGFloat kPreviewDarkBodyWhite = 0.18;
/* A full-screen preview's floating accessory: the capsule of a tab bar
 * accessory, kept above the home indicator by the same margin as its sides. */
static const CGFloat kPreviewAccessoryHeight = 56.0;
static const CGFloat kPreviewAccessoryMargin = 16.0;
static const CGFloat kBenchmarkScrollPointsPerSecond = 1500.0;
static const CGFloat kEdgeSwipeBackDistance = 80.0;
static const CGFloat kEdgeSwipeHorizontalRatio = 1.5;
static const CGFloat kBenchmarkMinimumFrameRate = 60.0;
static const CGFloat kBenchmarkPreferredFrameRate = 120.0;
static const CGFloat kBenchmarkHitchFrameCount = 2.0;
static const NSTimeInterval kBenchmarkDuration = 4.0;
static const NSTimeInterval kBenchmarkTraceDuration = 30.0;
static const CGFloat kLazyCollectionWidth = 400.0;
static const CGFloat kLazyCollectionHeight = 200.0;
static const CGFloat kLazyRowHeight = 44.0;
static const CGFloat kLazyItemSpacing = 8.0;
static const CGFloat kCodeFontSize = 13.0;
static const CGFloat kActivityPopoverAnchorSide = 1.0;
static const CGFloat kLazyMinimumItemWidth = 1.0;
static const CGFloat kLazyLayoutGuardPixels = 1.0;
static const NSInteger kLazyStackColumns = 1;
static const NSInteger kLazyGridColumns = 2;
static const CGFloat kPushTransitionDuration = 0.3;
static int bridge_UIKitNavigation_stack(lua_State *L);
static int bridge_UIKitNavigation_push(lua_State *L);
static int bridge_UIKitTabView_selectTab(lua_State *L);
static int bridge_UIKitNavigation_pop(lua_State *L);

#define LUA_OBJC_EXTERNAL_STATE_OWNER 1
#define LUA_OBJC_HTTP_USER_AGENT \
	@"Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) " \
	@"AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148"
#define LUA_OBJC_VIEW_CLASS UIView
#define LUA_OBJC_WINDOW_CLASS UIWindow
#define LUA_OBJC_VIEW_METATABLE "uiview"
#define LUA_OBJC_WINDOW_METATABLE "uiwindow"
#define LUA_OBJC_VIEWCONTROLLER_METATABLE "uiviewcontroller"
#include "../shared/lua_bridge_support.m"
#include "../shared/layout_invalidation.m"
#include "../shared/lua_error.m"
#include "../shared/lua_async.m"
#define LUA_OBJC_DOCUMENT_ROOT() \
	NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject
#include "../shared/lua_documents.m"
#include "../shared/credentials.m"
#include "../shared/session_cookies.m"
#include "../shared/performance_signpost.m"
#include "../shared/lua_dealloc_watch.m"

#include "curve_view.m"
#include "table_data_source.m"
#include "action_target.m"
#include "runtime.m"
#include "../shared/view_tree.m"
#include "../shared/notifications.m"
#include "../shared/flow_layout.m"
#include "layout.m"

#include "metatable.m"
#include "../shared/arc_path.m"
#include "views.m"
#include "controls.m"
#include "tables.m"
#include "platform.m"
#include "../shared/webview.m"
#include "constructors.m"
#include "../shared/paragraph.m"
#include "paragraph.m"
#include "../shared/mesh_gradient.m"
#include "text_field.m"
#include "hosting.m"
#include "preview.m"
#include "workspace.m"
#include "navigation.m"
#include "split_view.m"
#include "private_navigation_palettes.m"
#include "performance_probe.m"
#include "reorder_container.m"
#include "../shared/lazy_collection.m"
static const CGSize kGridTitleSize = {168, 36};
static const CGFloat kGridTitleFontSize = 15;
static const CGFloat kGridTitleMinimumScale = 0.65;
#include "sectioned_grid.m"
#include "format.m"
#include "layer_animation.m"
#include "byte_count.m"
#if LUA_PHOTOS
#include "photo_thumbnail.m"
#endif
#include "../shared/scene_models.m"
#include "../shared/scene_view.m"
#include "scene_assets.m"
static const UIEdgeInsets kImageViewerInset = {12, 0, 0, 16};
#include "presentation.m"
#include "game_center.m"
#include "video_editing.m"
#include "video_timeline.m"
#include "../shared/parity_batch.m"
#include "parity_batch.m"
#pragma mark - Module registration

static int bridge_bundle_preferred_languages(lua_State *L) {
	NSBundle *bundle = NSBundle.mainBundle;
	// Without localizations this is a development host, not a localized app.
	push_objc_value(L, bundle.localizations.count > 1 ? bundle.preferredLocalizations : @[]);
	return 1;
}

static const luaL_Reg bridge_lib[] = {
#if LUA_PHOTOS
	{"_photoThumbnail", bridge_photo_thumbnail},
#endif
	{"_sectionedGrid", bridge_sectioned_grid},
	{"reloadGrid", bridge_reload_grid},
	{"removeGridItems", bridge_remove_grid_items},
	{"appendGridSections", bridge_append_grid_sections},
	{"gridPosition", bridge_grid_position},
	{"setGridTitle", bridge_set_grid_title},
	{"_refreshControl", bridge_pull_to_refresh},
	{"localizedFormat", bridge_localized_format},
	{"_animatedLayer", bridge_animated_layer},
	{"_animateLayer", bridge_animate_layer},
	{"_strokeProgress", bridge_stroke_progress},
	{"animateByteCount", bridge_animate_byte_count},
	{"crossDissolve", bridge_cross_dissolve},
	{"_popToPage", bridge_pop_to_page},
	{"contentHeight", bridge_content_height},
	{"_pickVideos", bridge_pick_videos},
	{"_loadVideoFiles", bridge_load_video_files},
	{"_prepareVideo", bridge_prepare_video},
	{"_videoPlayer", bridge_video_player},
	{"_movieTimeline", bridge_movie_timeline},
	{"_trimTimeline", bridge_trim_timeline},
	{"_testMovieScrub", bridge_test_movie_scrub},
	{"_testMovieMove", bridge_test_movie_move},
	{"_testTrimAdjust", bridge_test_trim_adjust},
	{"_videoFilters", bridge_video_filters},
	{"_videoFilterThumbnails", bridge_video_filter_thumbnails},
	{"_presentVideo", bridge_present_video},
	{"Size", bridge_CGSize},
	{"Point", bridge_CGPoint},
	{"Rect", bridge_CGRect},
	{"_preview", bridge_preview},
	{"_documentPath", bridge_document_path},
	{"_documentRead", bridge_document_read},
	{"_documentWrite", bridge_document_write},
	{"_documentRemove", bridge_document_remove},
	{"_documentWriteData", bridge_document_write_data},
	{"_documentExists", bridge_document_exists},
	{"_documentList", bridge_document_list},
	{"_sessionCookieRead", bridge_session_cookie_read},
	{"_sessionCookieWrite", bridge_session_cookie_write},
	{"_sessionCookieRemove", bridge_session_cookie_remove},
	{"_credentialRead", bridge_credential_read},
	{"_credentialWrite", bridge_credential_write},
	{"_credentialRemove", bridge_credential_remove},
	{"_jsonEncode", bridge_json_encode},
	{"_focus", bridge_focus},
	{"_resignFocus", bridge_resign_focus},
	{"_hitTestTarget", bridge_hit_test_target},
	{"_parityMeasure", bridge_parity_measure},
	{"_parityCapturePNG", bridge_parity_capture_png},
	{"_parityWrite", bridge_parity_write},
	{"_parityJSON", bridge_parity_json},
	{"_parityReadJSON", bridge_parity_read_json},
	{"_parityDocumentsDirectory", bridge_parity_documents},
	{"_vstack", bridge_UIKitControls_vstack},
	{"_hstack", bridge_UIKitControls_hstack},
	{"_flowStack", bridge_UIKitControls_flowStack},
	{"_zstack", bridge_UIKitControls_zstack},
	{"_scrollView", bridge_UIKitControls_scrollView},
	{"_hsplit", bridge_UIKitControls_hsplit},
	{"_spacer", bridge_UIKitControls_spacer},
	{"_textFieldCallbacks", bridge_text_field_callbacks},
	{"_textFieldTestInput", bridge_text_field_test_input},
	{"_textFieldTestCommand", bridge_text_field_test_command},
	{"_textFieldTestFocus", bridge_text_field_test_focus},
	{"_textEditorCallbacks", bridge_text_editor_callbacks},
	{"_textEditorTestInput", bridge_text_editor_test_input},
	{"_clipboardCopy", bridge_clipboard_copy},
	{"_arc", bridge_arc},
	{"_curve", bridge_curve},
	{"_textField", bridge_UIKitControls_textField},
	{"_searchField", bridge_UIKitControls_searchField},
	{"_textEditor", bridge_UIKitControls_textEditor},
	{"_codeView", bridge_UIKitControls_codeView},
	{"_stageAsset", bridge_stage_asset},
	{"_sceneView", bridge_scene_view},
	{"_sceneGraph", bridge_scene_graph},
	{"_sceneBackground", bridge_scene_background},
	{"_sceneNodes", bridge_scene_nodes},
	{"_sceneSend", bridge_scene_send},
	{"_label", bridge_UIKitControls_label},
	{"_scaleLabel", bridge_scale_label},
	{"accessibilityTextSize", bridge_accessibility_text_size},
	{"_unavailableView", bridge_unavailable_view},
	{"_paragraph", bridge_UIKitControls_paragraph},
	{"_paragraphSetLinks", bridge_paragraph_set_links},
	{"_paragraphLinks", bridge_paragraph_links},
	{"_paragraphAttributes", bridge_paragraph_attributes},
	{"_testParagraphEditMenu", bridge_test_paragraph_edit_menu},
	{"_paragraphPerformLink", bridge_paragraph_perform_link},
	{"_hasLayoutAxis", bridge_has_layout_axis},
	LUA_OBJC_VIEW_TREE_FUNCTIONS
	LUA_OBJC_NOTIFICATION_FUNCTIONS
	{"_separator", bridge_UIKitControls_separator},
	{"_progressIndicator", bridge_UIKitControls_progressIndicator},
	{"_progressView", bridge_UIKitControls_progressView},
	{"_pageControl", bridge_UIKitControls_pageControl},
	{"_linearGradient", bridge_UIKitControls_linearGradient},
	{"_linearGradientColors", bridge_UIKitControls_linearGradientColors},
	LUA_OBJC_MESH_GRADIENT_FUNCTIONS
	{"_button", bridge_UIKitControls_button},
	{"_link", bridge_UIKitControls_link},
	{"_menu", bridge_UIKitControls_menu},
	{"_materialView", bridge_UIKitControls_materialView},
	{"_glassEffect", bridge_UIKitControls_glassEffect},
	{"_glassEffectContainer", bridge_UIKitControls_glassEffectContainer},
	LUA_OBJC_WEBVIEW_FUNCTIONS
	{"_idiom", bridge_idiom},
	{"_hapticsAvailable", bridge_UIKit_hapticsAvailable},
	{"_reduceMotionEnabled", bridge_UIKit_reduceMotionEnabled},
	{"_hapticImpact", bridge_UIKit_hapticImpact},
	{"_hapticSelection", bridge_UIKit_hapticSelection},
	{"_hapticNotification", bridge_UIKit_hapticNotification},
	{"_addTap", bridge_UIKit_addTap},
	{"_addDrag", bridge_UIKit_addDrag},
	{"_addEdgeSwipe", bridge_UIKit_addEdgeSwipe},
	{"_toggle", bridge_UIKitControls_toggle},
	{"_slider", bridge_UIKitControls_slider},
	{"_stepper", bridge_UIKitControls_stepper},
	{"_picker", bridge_UIKitControls_picker},
	{"_datePicker", bridge_UIKitControls_datePicker},
	{"_colorPicker", bridge_UIKitControls_colorPicker},
	{"_window", bridge_window},
	{"_installScene", bridge_install_scene},
	{"_splitView", bridge_split_view},
	{"_showContent", bridge_show_content},
	{"_hostingController", bridge_hosting_controller},
	{"_image", bridge_image},
	{"_imageData", bridge_image_data},
	{"_systemImage", bridge_system_image},
	{"_systemColor", bridge_system_color},
	{"_add", bridge_add},
	{"_layout", bridge_layout},
	{"_setContentSize", bridge_set_content_size},
	{"_tableview", bridge_tableview},
	{"_tableviewSidebar", bridge_tableview_sidebar},
	{"_testRowSwipe", bridge_test_row_swipe},
	{"_show", bridge_show},
	{"_font", bridge_font},
	{"_timerAfter", bridge_timer_after},
	{"_uptime", bridge_uptime},
	{"preferredLanguages", bridge_preferred_languages},
	{"bundlePreferredLanguages", bridge_bundle_preferred_languages},
	{"_httpRequest", bridge_http_request},
	{"_httpCancel", bridge_http_cancel},
	{"_jsonParse", bridge_json_parse},
	{"_tabview", bridge_tabview},
	{"_tabViewAccessory", bridge_tabview_accessory},
	{"_tabViewAddTab", bridge_UIKitTabView_addTab},
	{"_tabViewSelectTab", bridge_UIKitTabView_selectTab},
	{"_tabViewOnChange", bridge_UIKitTabView_onChange},
	{"_navigationStack", bridge_UIKitNavigation_stack},
	{"_pageToolbar", bridge_UIKitNavigation_page_toolbar},
	{"_navigationPalette", bridge_UIKitNavigation_palette},
	{"_benchmarkScroll", bridge_UIKitBenchmark_scroll},
	{"_benchmarkStart", bridge_UIKitBenchmark_start},
	{"_attachReorder", bridge_UIKitReorder_attach},
	{"_testReorderMove", bridge_UIKitReorder_testMove},
	LUA_OBJC_LAZY_COLLECTION_FUNCTIONS
	{"_navigationLink", bridge_UIKitNavigation_link},
	{"_presentSheet", bridge_UIKitPresentation_presentSheet},
	{"_shareFiles", bridge_UIKitPresentation_shareFiles},
	{"_printHTML", bridge_UIKitPresentation_printHTML},
	{"_importTextFiles", bridge_UIKitPresentation_importTextFiles},
	{"_dismiss", bridge_UIKitPresentation_dismiss},
	{"zoomImage", bridge_zoom_image},
	{"_confirm", bridge_UIKitPresentation_confirm},
	{"_setCurrentScope", bridge_set_current_scope},
	{"_getCurrentScope", bridge_get_current_scope},
	{"_invokeAction", bridge_invoke_action},
	{"_onWindowClose", bridge_on_window_close},
	{"_invalidateHandle", bridge_invalidate_handle},
	{"_watchDealloc", bridge_dealloc_watch},
	{"_deallocCount", bridge_dealloc_count},
	{"_deallocReset", bridge_dealloc_reset},
	{NULL, NULL},
};

static void register_metatable(lua_State *L, const char *name) {
	luaL_newmetatable(L, name);
	lua_pushcfunction(L, gc_objc);
	lua_setfield(L, -2, "__gc");
	lua_pushcfunction(L, nsview_index);
	lua_setfield(L, -2, "__index");
	lua_pushcfunction(L, nsview_newindex);
	lua_setfield(L, -2, "__newindex");
	lua_pop(L, 1);
}

int luaopen_UIKitNative(lua_State *L) {
	install_external_lua_state_owner(L);
	lua_objc_init_handles(L);
	register_luareg_metatable(L);

	register_metatable(L, "uiview");
	register_metatable(L, "uiwindow");
	register_metatable(L, "uiviewcontroller");
	register_metatable(L, "nsobject");
#define GEN_STRUCT_REGISTER
#include "structs.m"
#undef GEN_STRUCT_REGISTER
	luaL_newlib(L, bridge_lib);
	luaL_newlib(L, gameCenter_lib);
	lua_setfield(L, -2, "gameCenter");
	return 1;
}
