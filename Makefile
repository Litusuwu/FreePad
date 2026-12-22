# Requiere Xcode 26 (sudo xcode-select -s /Applications/Xcode.app) y XcodeGen (brew install xcodegen)
DERIVED := build
APP := $(DERIVED)/Build/Products/Release/FreePad.app
VERSION := $(shell awk -F'"' '/MARKETING_VERSION:/ {print $$2; exit}' project.yml)
DMG := dist/FreePad-$(VERSION).dmg

# Firma con el primer certificado "Apple Development" del llavero (si hay): así el permiso
# de Accesibilidad sobrevive a cada recompilación. Sin certificado, firma ad-hoc ("-").
SIGN_ID ?= $(or $(shell security find-identity -v -p codesigning 2>/dev/null | awk '/Apple Development/ {print $$2; exit}'),-)
SIGN = CODE_SIGN_IDENTITY=$(SIGN_ID) CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER=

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

# DMG para publicar: firma ad-hoc (no incrusta tu certificado personal en la descarga)
dmg:
	$(MAKE) build SIGN_ID=-
	scripts/make-dmg.sh $(APP) $(DMG)

clean:
	rm -rf $(DERIVED) FreePad.xcodeproj Launchpad.xcodeproj dist
