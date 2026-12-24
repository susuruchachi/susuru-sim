#include <gdextension_interface.h>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/core/defs.hpp>
#include <godot_cpp/godot.hpp>

#include "ios_file_picker.h"
#include "ios_photo_saver.h"
#include "ios_window_info.h"

using namespace godot;

static void initialize_ios_file_picker(ModuleInitializationLevel p_level) {
	if (p_level != MODULE_INITIALIZATION_LEVEL_SCENE) {
		return;
	}
	GDREGISTER_CLASS(IOSFilePicker);
	GDREGISTER_CLASS(IOSWindowInfo);
	GDREGISTER_CLASS(IOSPhotoSaver);
}

static void uninitialize_ios_file_picker(ModuleInitializationLevel p_level) {
}

extern "C" {
GDExtensionBool GDE_EXPORT ios_file_picker_init(GDExtensionInterfaceGetProcAddress p_get_proc_address,
		const GDExtensionClassLibraryPtr p_library, GDExtensionInitialization *r_initialization) {
	GDExtensionBinding::InitObject init_obj(p_get_proc_address, p_library, r_initialization);
	init_obj.register_initializer(initialize_ios_file_picker);
	init_obj.register_terminator(uninitialize_ios_file_picker);
	init_obj.set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_SCENE);
	return init_obj.init();
}
}
