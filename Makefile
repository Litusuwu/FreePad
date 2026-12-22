# Requiere Xcode 26 (sudo xcode-select -s /Applications/Xcode.app) y XcodeGen (brew install xcodegen)
DERIVED ?= build
APP = $(DERIVED)/Build/Products/Release/FreePad.app
VERSION := $(shell awk -F'"' '/MARKETING_VERSION:/ {print $$2; exit}' project.yml)
DMG := dist/FreePad-$(VERSION).dmg

# Firma con el primer certificado "Apple Development" del llavero (si hay): así el permiso
# de Accesibilidad sobrevive a cada recompilación. Sin certificado, firma ad-hoc ("-").
SIGN_ID ?= $(or $(shell security find-identity -v -p codesigning 2>/dev/null | awk '/Apple Development/ {print $$2; exit}'),-)
# make install ICON=apps → usa el icono de la app "Apps" del sistema (solo en tu Mac, nunca en el DMG)
ICON ?= freepad
ICON_FLAG = $(if $(filter apps,$(ICON)),FREEPAD_SYSTEM_ICON=1 FREEPAD_ICON_NAME=AppIcon ASSETCATALOG_COMPILER_APPICON_NAME=,FREEPAD_SYSTEM_ICON=0 FREEPAD_ICON_NAME=FreePad)
SIGN = $(ICON_FLAG) CODE_SIGN_IDENTITY=$(SIGN_ID) CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER=

.PHONY: project build debug test run install dmg clean

project:
	xcodegen generate

build: project
	xcodebuild -project FreePad.xcodeproj -scheme FreePad -destination 'platform=macOS,arch=arm64' -configuration Release \
		-derivedDataPath $(DERIVED) $(SIGN) build -quiet

debug: project
	xcodebuild -project FreePad.xcodeproj -scheme FreePad -destination 'platform=macOS,arch=arm64' -configuration Debug \
		-derivedDataPath $(DERIVED) $(SIGN) build -quiet

test: project
	xcodebuild -project FreePad.xcodeproj -scheme FreePad -destination 'platform=macOS,arch=arm64' -derivedDataPath $(DERIVED) test -quiet

run: build
	open $(APP)

# Para "Abrir al iniciar sesión" la app debe estar en /Applications
install: build
	rm -rf /Applications/FreePad.app
	cp -R $(APP) /Applications/
	open /Applications/FreePad.app

# DMG para publicar: build limpio aparte, firma ad-hoc (no incrusta tu certificado personal)
# y siempre con el icono de FreePad
dmg:
	rm -rf build-dist
	$(MAKE) build SIGN_ID=- ICON=freepad DERIVED=build-dist
	scripts/make-dmg.sh build-dist/Build/Products/Release/FreePad.app $(DMG)

clean:
	rm -rf $(DERIVED) build-dist FreePad.xcodeproj Launchpad.xcodeproj dist
