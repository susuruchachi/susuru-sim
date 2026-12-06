#include "ios_file_picker.h"

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/string.hpp>

#import <UIKit/UIKit.h>

using namespace godot;

@interface SusuruSimDocPickerDelegate : NSObject <UIDocumentPickerDelegate>
@property(nonatomic, assign) IOSFilePicker *owner;
@end

@implementation SusuruSimDocPickerDelegate

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
	NSFileManager *fm = NSFileManager.defaultManager;
	NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:
			[NSString stringWithFormat:@"picked-%.0f", NSDate.date.timeIntervalSince1970 * 1000.0]];
	[fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
	PackedStringArray out;
	for (NSURL *url in urls) {
		BOOL scoped = [url startAccessingSecurityScopedResource];
		NSString *dst = [dir stringByAppendingPathComponent:url.lastPathComponent];
		[fm removeItemAtPath:dst error:nil];
		NSError *err = nil;
		if ([fm copyItemAtURL:url toURL:[NSURL fileURLWithPath:dst] error:&err]) {
			out.push_back(String::utf8(dst.UTF8String));
		} else {
			NSLog(@"SusuruSim: copy failed %@: %@", url, err);
		}
		if (scoped) {
			[url stopAccessingSecurityScopedResource];
		}
	}
	if (self.owner) {
		self.owner->notify_picked(out);
	}
}

- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller {
	if (self.owner) {
		self.owner->notify_canceled();
	}
}

@end

static UIViewController *susuru_top_view_controller() {
	UIWindow *win = nil;
	if (@available(iOS 13.0, *)) {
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
	}
	if (win == nil) {
		id<UIApplicationDelegate> app = UIApplication.sharedApplication.delegate;
		if ([app respondsToSelector:@selector(window)]) {
			win = app.window;
		}
	}
	UIViewController *vc = win.rootViewController;
	while (vc.presentedViewController) {
		vc = vc.presentedViewController;
	}
	return vc;
}

void IOSFilePicker::_bind_methods() {
	ClassDB::bind_method(D_METHOD("pick", "allow_multiple"), &IOSFilePicker::pick);
	ADD_SIGNAL(MethodInfo("files_picked", PropertyInfo(Variant::PACKED_STRING_ARRAY, "paths")));
	ADD_SIGNAL(MethodInfo("canceled"));
}

bool IOSFilePicker::pick(bool p_allow_multiple) {
	UIViewController *vc = susuru_top_view_controller();
	if (vc == nil) {
		return false;
	}
	SusuruSimDocPickerDelegate *d = nil;
	if (delegate) {
		d = (__bridge SusuruSimDocPickerDelegate *)delegate;
	} else {
		d = [SusuruSimDocPickerDelegate new];
		d.owner = this;
		delegate = (__bridge_retained void *)d;
	}
	// public.item = どんなファイルでも選べる (.glb などは iOS が種類を知らないので、絞ると選べなくなる)
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
	UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc]
			initWithDocumentTypes:@[ @"public.item" ]
						   inMode:UIDocumentPickerModeImport];
#pragma clang diagnostic pop
	picker.delegate = d;
	picker.allowsMultipleSelection = p_allow_multiple;
	picker.modalPresentationStyle = UIModalPresentationFormSheet;
	[vc presentViewController:picker animated:YES completion:nil];
	return true;
}

void IOSFilePicker::notify_picked(const PackedStringArray &p_paths) {
	call_deferred("emit_signal", "files_picked", p_paths);
}

void IOSFilePicker::notify_canceled() {
	call_deferred("emit_signal", "canceled");
}

IOSFilePicker::~IOSFilePicker() {
	if (delegate) {
		SusuruSimDocPickerDelegate *d = (__bridge_transfer SusuruSimDocPickerDelegate *)delegate;
		d.owner = nullptr;
		delegate = nullptr;
	}
}
