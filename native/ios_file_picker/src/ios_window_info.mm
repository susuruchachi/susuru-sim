#include "ios_window_info.h"

#include <godot_cpp/core/class_db.hpp>

#import <UIKit/UIKit.h>
#import <objc/message.h>

using namespace godot;

// 窓のボタンの高さが分からないときに空ける高さ [ポイント]
static const CGFloat WINDOW_CONTROLS_H = 40.0;

/// iOS 26 の「角の部品をよけた安全な範囲」の上の余白。
/// 古い SDK (Xcode 16) でも作れるよう、[UIViewLayoutRegion safeAreaLayoutRegionWithCornerAdaptation:] と
/// [UIView edgeInsetsForLayoutRegion:] を名前で呼ぶ。無ければ 0。
static CGFloat susuru_corner_top(UIView *view) {
	Class region_class = NSClassFromString(@"UIViewLayoutRegion");
	SEL make = NSSelectorFromString(@"safeAreaLayoutRegionWithCornerAdaptation:");
	SEL insets = NSSelectorFromString(@"edgeInsetsForLayoutRegion:");
	if (region_class == Nil || ![region_class respondsToSelector:make] || ![view respondsToSelector:insets]) {
		return 0.0;
	}
	const NSUInteger vertical = 2; // UIViewLayoutRegionAdaptivityAxisVertical
	id region = ((id(*)(id, SEL, NSUInteger))objc_msgSend)(region_class, make, vertical);
	if (region == nil) {
		return 0.0;
	}
	return ((UIEdgeInsets(*)(id, SEL, id))objc_msgSend)(view, insets, region).top;
}

void IOSWindowInfo::_bind_methods() {
	ClassDB::bind_method(D_METHOD("top_inset"), &IOSWindowInfo::top_inset);
}

double IOSWindowInfo::top_inset() const {
	UIWindow *win = nil;
	for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
		if (![scene isKindOfClass:UIWindowScene.class]) {
			continue;
		}
		for (UIWindow *w in ((UIWindowScene *)scene).windows) {
			if (w.isKeyWindow || win == nil) {
				win = w;
			}
		}
	}
	if (win == nil) {
		return 0.0;
	}
	CGFloat top = MAX(win.safeAreaInsets.top, susuru_corner_top(win));
	UIView *view = win.rootViewController.view;
	if (view != nil) {
		top = MAX(top, susuru_corner_top(view));
	}
	if (@available(iOS 26.0, *)) {
		// 窓で動いているのに余白が知らされないときも、窓のボタンの分は空ける
		if (UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad && !win.windowScene.isFullScreen) {
			top = MAX(top, WINDOW_CONTROLS_H);
		}
	}
	return top;
}
