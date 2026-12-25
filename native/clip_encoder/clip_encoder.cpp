// 画面のコマ (RGBA) を H.264 に縮める小さな GDExtension。撮影したときに残す「直前の動画」に使う。
// godot-cpp は使わず C の口だけで書いてあるので、短い時間で作れる (build.sh)。中身は Cisco の OpenH264 (BSD)。
//
//   ClipEncoder.open(幅, 高さ, 毎秒のコマ数, kbps) -> bool      幅と高さは偶数
//   ClipEncoder.encode(rgba, 鍵のコマにするか, 時刻ms) -> PackedByteArray   Annex B の NAL。失敗したら空
#include "gdextension_interface.h"

#include <cstdint>
#include <cstring>
#include <vector>

#include "codec_api.h"

#if defined(_WIN32)
#define EXPORT extern "C" __declspec(dllexport)
#else
#define EXPORT extern "C" __attribute__((visibility("default")))
#endif

namespace {

struct Encoder {
	ISVCEncoder *enc = nullptr;
	int w = 0, h = 0;
	std::vector<uint8_t> yuv;

	~Encoder() { close(); }

	void close() {
		if (enc) {
			enc->Uninitialize();
			WelsDestroySVCEncoder(enc);
			enc = nullptr;
		}
	}

	bool open(int p_w, int p_h, int fps, int kbps) {
		close();
		if (p_w < 16 || p_h < 16 || (p_w & 1) || (p_h & 1) || WelsCreateSVCEncoder(&enc) != 0) {
			return false;
		}
		int quiet = WELS_LOG_QUIET;
		enc->SetOption(ENCODER_OPTION_TRACE_LEVEL, &quiet);
		SEncParamExt p;
		enc->GetDefaultParams(&p);
		p.iUsageType = CAMERA_VIDEO_REAL_TIME;
		p.iPicWidth = p_w;
		p.iPicHeight = p_h;
		p.fMaxFrameRate = float(fps);
		p.iTargetBitrate = kbps * 1000;
		p.iMaxBitrate = UNSPECIFIED_BIT_RATE;
		p.iRCMode = RC_BITRATE_MODE;
		p.bEnableFrameSkip = false;
		p.iComplexityMode = LOW_COMPLEXITY;
		p.uiIntraPeriod = fps; // 1 秒ごとに、そこから再生を始められるコマ
		p.eSpsPpsIdStrategy = CONSTANT_ID;
		p.iMultipleThreadIdc = 1;
		p.iSpatialLayerNum = 1;
		SSpatialLayerConfig &l = p.sSpatialLayers[0];
		l.iVideoWidth = p_w;
		l.iVideoHeight = p_h;
		l.fFrameRate = p.fMaxFrameRate;
		l.iSpatialBitrate = p.iTargetBitrate;
		l.iMaxSpatialBitrate = UNSPECIFIED_BIT_RATE;
		l.uiProfileIdc = PRO_BASELINE;
		// 色は BT.709 (下の to_yuv と合わせる)
		l.bVideoSignalTypePresent = true;
		l.uiVideoFormat = VF_UNDEF;
		l.bFullRange = false;
		l.bColorDescriptionPresent = true;
		l.uiColorPrimaries = CP_BT709;
		l.uiTransferCharacteristics = TRC_BT709;
		l.uiColorMatrix = CM_BT709;
		if (enc->InitializeExt(&p) != 0) {
			WelsDestroySVCEncoder(enc);
			enc = nullptr;
			return false;
		}
		w = p_w;
		h = p_h;
		yuv.resize(size_t(w) * h * 3 / 2);
		return true;
	}

	// RGBA → YUV 4:2:0 (BT.709、16〜235)
	void to_yuv(const uint8_t *src) {
		uint8_t *y = yuv.data(), *u = y + size_t(w) * h, *v = u + size_t(w) * h / 4;
		for (int j = 0; j < h; j++) {
			const uint8_t *s = src + size_t(j) * w * 4;
			for (int i = 0; i < w; i++, s += 4) {
				*y++ = uint8_t((47 * s[0] + 157 * s[1] + 16 * s[2] + 4224) >> 8);
			}
		}
		for (int j = 0; j < h; j += 2) {
			const uint8_t *a = src + size_t(j) * w * 4, *b = a + size_t(w) * 4;
			for (int i = 0; i < w; i += 2, a += 8, b += 8) {
				int r = a[0] + a[4] + b[0] + b[4], g = a[1] + a[5] + b[1] + b[5], bl = a[2] + a[6] + b[2] + b[6];
				*u++ = uint8_t((-26 * r - 86 * g + 112 * bl + 131584) >> 10);
				*v++ = uint8_t((112 * r - 102 * g - 10 * bl + 131584) >> 10);
			}
		}
	}

	bool encode(const uint8_t *rgba, bool key, int64_t ms, std::vector<uint8_t> &out) {
		out.clear();
		to_yuv(rgba);
		SSourcePicture pic;
		memset(&pic, 0, sizeof(pic));
		pic.iColorFormat = videoFormatI420;
		pic.iPicWidth = w;
		pic.iPicHeight = h;
		pic.iStride[0] = w;
		pic.iStride[1] = pic.iStride[2] = w / 2;
		pic.pData[0] = yuv.data();
		pic.pData[1] = pic.pData[0] + size_t(w) * h;
		pic.pData[2] = pic.pData[1] + size_t(w) * h / 4;
		pic.uiTimeStamp = ms;
		if (key) {
			enc->ForceIntraFrame(true);
		}
		SFrameBSInfo info;
		memset(&info, 0, sizeof(info));
		if (enc->EncodeFrame(&pic, &info) != cmResultSuccess) {
			return false;
		}
		for (int i = 0; i < info.iLayerNum; i++) {
			const SLayerBSInfo &l = info.sLayerInfo[i];
			size_t n = 0;
			for (int k = 0; k < l.iNalCount; k++) {
				n += size_t(l.pNalLengthInByte[k]);
			}
			out.insert(out.end(), l.pBsBuf, l.pBsBuf + n);
		}
		return true;
	}
};

// ---- ここから Godot とのつなぎ ----

struct Opaque {
	alignas(8) uint8_t b[40]; // Variant (24)・PackedByteArray (16)・StringName/String (8) が入る大きさ
};

GDExtensionInterfaceGetProcAddress get_proc;
GDExtensionClassLibraryPtr lib;
GDExtensionInterfaceStringNameNewWithLatin1Chars sname_new;
GDExtensionInterfaceStringNewWithLatin1Chars string_new;
GDExtensionInterfaceClassdbConstructObject2 construct_object;
GDExtensionInterfaceObjectSetInstance set_instance;
GDExtensionInterfacePackedByteArrayOperatorIndex bytes_at;
GDExtensionInterfacePackedByteArrayOperatorIndexConst bytes_at_const;
GDExtensionPtrBuiltInMethod bytes_size, bytes_resize;
GDExtensionPtrConstructor bytes_new;
GDExtensionPtrDestructor bytes_free;
GDExtensionVariantFromTypeConstructorFunc from_bool, from_bytes;
GDExtensionTypeFromVariantConstructorFunc to_bool, to_int, to_bytes;
Opaque cls, parent, empty_name, empty_string;

template <class T>
void load(T &f, const char *name) {
	f = reinterpret_cast<T>(get_proc(name));
}

GDExtensionObjectPtr create(void *, GDExtensionBool) {
	GDExtensionObjectPtr o = construct_object(&parent);
	set_instance(o, &cls, new Encoder);
	return o;
}

void destroy(void *, GDExtensionClassInstancePtr p) {
	delete static_cast<Encoder *>(p);
}

void open_ptr(void *, GDExtensionClassInstancePtr p, const GDExtensionConstTypePtr *a, GDExtensionTypePtr r) {
	auto i = [&](int k) { return int(*static_cast<const int64_t *>(a[k])); };
	*static_cast<GDExtensionBool *>(r) = static_cast<Encoder *>(p)->open(i(0), i(1), i(2), i(3));
}

void encode_ptr(void *, GDExtensionClassInstancePtr p, const GDExtensionConstTypePtr *a, GDExtensionTypePtr r) {
	Encoder *e = static_cast<Encoder *>(p);
	int64_t n = 0;
	bytes_size(const_cast<GDExtensionTypePtr>(a[0]), nullptr, &n, 0);
	std::vector<uint8_t> out;
	if (e->enc && n == int64_t(e->w) * e->h * 4) {
		e->encode(bytes_at_const(a[0], 0), *static_cast<const GDExtensionBool *>(a[1]), *static_cast<const int64_t *>(a[2]), out);
	}
	int64_t size = int64_t(out.size()), err = 0;
	GDExtensionConstTypePtr args[1] = { &size };
	bytes_resize(r, args, &err, 1);
	if (size > 0) {
		memcpy(bytes_at(r, 0), out.data(), out.size());
	}
}

bool check_count(GDExtensionInt n, int want, GDExtensionCallError *err) {
	err->error = n < want ? GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS : n > want ? GDEXTENSION_CALL_ERROR_TOO_MANY_ARGUMENTS : GDEXTENSION_CALL_OK;
	err->expected = want;
	return n == want;
}

void open_call(void *u, GDExtensionClassInstancePtr p, const GDExtensionConstVariantPtr *a, GDExtensionInt n, GDExtensionVariantPtr r, GDExtensionCallError *err) {
	if (!check_count(n, 4, err)) {
		return;
	}
	int64_t v[4];
	GDExtensionConstTypePtr args[4];
	for (int k = 0; k < 4; k++) {
		to_int(&v[k], const_cast<GDExtensionVariantPtr>(a[k]));
		args[k] = &v[k];
	}
	GDExtensionBool ok = 0;
	open_ptr(u, p, args, &ok);
	from_bool(r, &ok);
}

void encode_call(void *u, GDExtensionClassInstancePtr p, const GDExtensionConstVariantPtr *a, GDExtensionInt n, GDExtensionVariantPtr r, GDExtensionCallError *err) {
	if (!check_count(n, 3, err)) {
		return;
	}
	Opaque rgba, out;
	GDExtensionBool key = 0;
	int64_t ms = 0;
	to_bytes(&rgba, const_cast<GDExtensionVariantPtr>(a[0]));
	to_bool(&key, const_cast<GDExtensionVariantPtr>(a[1]));
	to_int(&ms, const_cast<GDExtensionVariantPtr>(a[2]));
	bytes_new(&out, nullptr);
	GDExtensionConstTypePtr args[3] = { &rgba, &key, &ms };
	encode_ptr(u, p, args, &out);
	from_bytes(r, &out);
	bytes_free(&out);
	bytes_free(&rgba);
}

void add_method(const char *name, GDExtensionClassMethodCall call, GDExtensionClassMethodPtrCall ptrcall,
		GDExtensionVariantType ret, const GDExtensionVariantType *types, int count) {
	GDExtensionInterfaceClassdbRegisterExtensionClassMethod reg;
	load(reg, "classdb_register_extension_class_method");
	static const char *arg_names[4] = { "a", "b", "c", "d" };
	const uint32_t usage = 6; // PROPERTY_USAGE_DEFAULT
	Opaque sn, an[4];
	GDExtensionPropertyInfo info[4];
	GDExtensionClassMethodArgumentMetadata meta[4];
	sname_new(&sn, name, false);
	for (int i = 0; i < count; i++) {
		sname_new(&an[i], arg_names[i], false);
		info[i] = { types[i], &an[i], &empty_name, 0, &empty_string, usage };
		meta[i] = GDEXTENSION_METHOD_ARGUMENT_METADATA_NONE;
	}
	GDExtensionPropertyInfo ri = { ret, &empty_name, &empty_name, 0, &empty_string, usage };
	GDExtensionClassMethodInfo m;
	memset(&m, 0, sizeof(m));
	m.name = &sn;
	m.call_func = call;
	m.ptrcall_func = ptrcall;
	m.method_flags = GDEXTENSION_METHOD_FLAGS_DEFAULT;
	m.has_return_value = true;
	m.return_value_info = &ri;
	m.return_value_metadata = GDEXTENSION_METHOD_ARGUMENT_METADATA_NONE;
	m.argument_count = uint32_t(count);
	m.arguments_info = info;
	m.arguments_metadata = meta;
	reg(lib, &cls, &m);
}

void initialize(void *, GDExtensionInitializationLevel level) {
	if (level != GDEXTENSION_INITIALIZATION_SCENE) {
		return;
	}
	sname_new(&cls, "ClipEncoder", false);
	sname_new(&parent, "RefCounted", false);
	sname_new(&empty_name, "", false);
	string_new(&empty_string, "");
	GDExtensionInterfaceClassdbRegisterExtensionClass4 reg;
	load(reg, "classdb_register_extension_class4");
	GDExtensionClassCreationInfo4 ci;
	memset(&ci, 0, sizeof(ci));
	ci.is_exposed = true;
	ci.create_instance_func = create;
	ci.free_instance_func = destroy;
	reg(lib, &cls, &parent, &ci);
	const GDExtensionVariantType I = GDEXTENSION_VARIANT_TYPE_INT, B = GDEXTENSION_VARIANT_TYPE_BOOL, P = GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY;
	const GDExtensionVariantType open_types[] = { I, I, I, I }, encode_types[] = { P, B, I };
	add_method("open", open_call, open_ptr, B, open_types, 4);
	add_method("encode", encode_call, encode_ptr, P, encode_types, 3);
}

void deinitialize(void *, GDExtensionInitializationLevel level) {
	if (level != GDEXTENSION_INITIALIZATION_SCENE) {
		return;
	}
	GDExtensionInterfaceClassdbUnregisterExtensionClass unreg;
	load(unreg, "classdb_unregister_extension_class");
	unreg(lib, &cls);
}

} // namespace

EXPORT GDExtensionBool clip_encoder_init(GDExtensionInterfaceGetProcAddress get, GDExtensionClassLibraryPtr p_lib, GDExtensionInitialization *init) {
	get_proc = get;
	lib = p_lib;
	load(sname_new, "string_name_new_with_latin1_chars");
	load(string_new, "string_new_with_latin1_chars");
	load(construct_object, "classdb_construct_object2");
	load(set_instance, "object_set_instance");
	load(bytes_at, "packed_byte_array_operator_index");
	load(bytes_at_const, "packed_byte_array_operator_index_const");
	GDExtensionInterfaceVariantGetPtrBuiltinMethod builtin;
	GDExtensionInterfaceVariantGetPtrConstructor ctor;
	GDExtensionInterfaceVariantGetPtrDestructor dtor;
	GDExtensionInterfaceGetVariantFromTypeConstructor from;
	GDExtensionInterfaceGetVariantToTypeConstructor to;
	load(builtin, "variant_get_ptr_builtin_method");
	load(ctor, "variant_get_ptr_constructor");
	load(dtor, "variant_get_ptr_destructor");
	load(from, "get_variant_from_type_constructor");
	load(to, "get_variant_to_type_constructor");
	const GDExtensionVariantType P = GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY;
	Opaque n;
	sname_new(&n, "size", false);
	bytes_size = builtin(P, &n, 3173160232);
	sname_new(&n, "resize", false);
	bytes_resize = builtin(P, &n, 848867239);
	bytes_new = ctor(P, 0);
	bytes_free = dtor(P);
	from_bool = from(GDEXTENSION_VARIANT_TYPE_BOOL);
	from_bytes = from(P);
	to_bool = to(GDEXTENSION_VARIANT_TYPE_BOOL);
	to_int = to(GDEXTENSION_VARIANT_TYPE_INT);
	to_bytes = to(P);
	init->minimum_initialization_level = GDEXTENSION_INITIALIZATION_SCENE;
	init->userdata = nullptr;
	init->initialize = initialize;
	init->deinitialize = deinitialize;
	return bytes_size && bytes_resize;
}
