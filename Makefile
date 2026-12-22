APPIMAGE := RO-Latam-Linux-x86_64.AppImage

SOURCES := appimage/AppRun \
           appimage/ro-latam-linux.desktop \
           appimage/ro-latam-linux.png \
           appimage/build.sh \
           tools/common.sh \
           tools/patch_wintrust.py \
           tools/bcrypt/original.sha256 \
           tools/bcrypt/i386-windows/bcrypt.dll \
           tools/bcrypt/x86_64-windows/bcrypt.dll \
           tools/steam_stub/steam_stub.exe

.PHONY: all appimage clean

all: appimage

appimage: $(APPIMAGE)

$(APPIMAGE): $(SOURCES)
	./appimage/build.sh

clean:
	rm -rf appimage/build "$(APPIMAGE)"
