module webview

$if linux {
	#pkgconfig gio-2.0
	#flag linux -ldl
	#include "@VMODROOT/secure_storage_native.h"
} $else $if darwin {
	#flag darwin -framework Security -framework CoreFoundation
	#include "@VMODROOT/secure_storage_native.h"
} $else $if windows {
	#flag windows -ladvapi32
	#include "@VMODROOT/secure_storage_native.h"
} $else $if android {
	#include "@VMODROOT/secure_storage_android.h"
}

$if linux || darwin || windows {
	fn C.vulpi_credential_set(app &char, key &char, value &char) int
	fn C.vulpi_credential_get(app &char, key &char, status &i32) &char
	fn C.vulpi_credential_delete(app &char, key &char) int
	fn C.vulpi_credential_free(value &char)

	fn native_credential_set(app string, key string, value string) ! {
		if C.vulpi_credential_set(app.str, key.str, value.str) != 1 {
			return error('secure storage: OS vault write failed or unavailable')
		}
	}

	fn native_credential_get(app string, key string) !CredentialValue {
		mut status := i32(-1)
		unsafe {
			value := C.vulpi_credential_get(app.str, key.str, &status)
			if value != nil {
				defer { C.vulpi_credential_free(value) }
				return CredentialValue{
					found: true
					value: value.vstring().clone()
				}
			}
		}
		if status == 0 {
			return CredentialValue{}
		}
		return error('secure storage: OS vault read failed or unavailable')
	}

	fn native_credential_delete(app string, key string) ! {
		if C.vulpi_credential_delete(app.str, key.str) != 1 {
			return error('secure storage: OS vault delete failed or unavailable')
		}
	}
}

// Android: Keystore-backed AES-GCM through the VulpiBridge JNI methods.
$if android {
	fn C.vulpi_credential_android_set(app &char, key &char, value &u8, value_len i32) i32
	fn C.vulpi_credential_android_get(app &char, key &char, status &i32, out_len &i32) &u8
	fn C.vulpi_credential_android_delete(app &char, key &char) i32
	fn C.vulpi_credential_android_free(value &u8, len i32)

	fn native_credential_set(app string, key string, value string) ! {
		if C.vulpi_credential_android_set(app.str, key.str, value.str, i32(value.len)) != 1 {
			return error('secure storage: Android Keystore write failed or unavailable')
		}
	}

	fn native_credential_get(app string, key string) !CredentialValue {
		mut status := i32(-1)
		mut n := i32(0)
		unsafe {
			value := C.vulpi_credential_android_get(app.str, key.str, &status, &n)
			if value != nil {
				defer { C.vulpi_credential_android_free(value, n) }
				return CredentialValue{
					found: true
					value: tos(value, int(n)).clone()
				}
			}
		}
		if status == 0 {
			return CredentialValue{}
		}
		return error('secure storage: Android Keystore read failed or unavailable')
	}

	fn native_credential_delete(app string, key string) ! {
		if C.vulpi_credential_android_delete(app.str, key.str) != 1 {
			return error('secure storage: Android Keystore delete failed or unavailable')
		}
	}
}
