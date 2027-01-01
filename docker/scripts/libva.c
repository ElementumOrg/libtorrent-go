// Stands in for libva, which belongs to the system like its drivers: linked directly, Elementum would not start without it.
// FFmpeg asks for a display first. That loads the library, and all other calls jump to it.
#include <dlfcn.h>
#include <stddef.h>
#include <va/va.h>

// A call that this system's libva is too old for
__attribute__((used)) static VAStatus missing(void) { return VA_STATUS_ERROR_UNIMPLEMENTED; }

#define FUNCTIONS(F) \
	F(vaAcquireBufferHandle) F(vaBeginPicture) F(vaCreateBuffer) F(vaCreateConfig) F(vaCreateContext) F(vaCreateImage) F(vaCreateSurfaces) \
	F(vaDeriveImage) F(vaDestroyBuffer) F(vaDestroyConfig) F(vaDestroyContext) F(vaDestroyImage) F(vaDestroySurfaces) F(vaEndPicture) \
	F(vaEntrypointStr) F(vaErrorStr) F(vaExportSurfaceHandle) F(vaGetConfigAttributes) F(vaGetDisplayAttributes) F(vaGetImage) F(vaInitialize) \
	F(vaMapBuffer) F(vaMaxNumEntrypoints) F(vaMaxNumImageFormats) F(vaMaxNumProfiles) F(vaProfileStr) F(vaPutImage) F(vaQueryConfigEntrypoints) \
	F(vaQueryConfigProfiles) F(vaQueryImageFormats) F(vaQuerySurfaceAttributes) F(vaQueryVendorString) F(vaQueryVideoProcPipelineCaps) \
	F(vaReleaseBufferHandle) F(vaRenderPicture) F(vaSetDriverName) F(vaSetErrorCallback) F(vaSetInfoCallback) F(vaSyncBuffer) F(vaSyncSurface) \
	F(vaTerminate) F(vaUnmapBuffer)

// Hidden, as Kodi has the real ones in the same process
#define STUB(name) \
	__attribute__((used)) static void *name##_address = missing; \
	__asm__(".text\n.globl " #name "\n.hidden " #name "\n.type " #name ", @function\n" #name ": jmp *" #name "_address(%rip)\n");
FUNCTIONS(STUB)

__attribute__((visibility("hidden"))) VADisplay vaGetDisplayDRM(int fd)
{
	static VADisplay (*get)(int); // the same values again when two threads come here at once
	if (!get) {
		void *va = dlopen("libva.so.2", RTLD_NOW | RTLD_LOCAL), *drm = dlopen("libva-drm.so.2", RTLD_NOW | RTLD_LOCAL), *f;
		if (!va || !drm) return NULL;
#define LOAD(name) if ((f = dlsym(va, #name))) name##_address = f;
		FUNCTIONS(LOAD)
		get = (VADisplay (*)(int))dlsym(drm, "vaGetDisplayDRM");
	}
	return get ? get(fd) : NULL;
}
