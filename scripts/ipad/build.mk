.DEFAULT_GOAL := app
.DELETE_ON_ERROR:
DEVELOPER_DIR ?= /Applications/Xcode.app/Contents/Developer
export DEVELOPER_DIR
SDK ?= iphoneos
ARCH ?= arm64
APP ?= studio
IOS_MIN ?= $(if $(filter photos,$(APP)),18.0,26.5)
APP_DIR ?= apps/$(APP)
APP_ENTITLEMENTS := $(wildcard $(APP_DIR)/AppStore.entitlements)
BUNDLE_ID ?= org.luaobjc.$(if $(filter photos,$(APP)),diskmap,$(APP))
TEAM ?=
PROFILE ?=
IPAD_DEVICE ?=
DEVICE_TYPE ?= $(if $(filter photos,$(APP)),iPhone,iPad)
APP_ENTRY ?= $(APP_DIR)/init.lua
ifeq ($(APP),photos)
APP_DISPLAY_NAME ?= Diskmap
APP_BUNDLE ?= Diskmap
DEVICE_FAMILY ?= 1
FILE_SHARING ?= 0
else
APP_DISPLAY_NAME ?= $(if $(filter studio,$(APP)),Luapp,$(if $(filter adventure-arena,$(APP)),Elsewhere,$(if $(filter clipjoin,$(APP)),Clip Join,$(if $(filter stocks,$(APP)),Stocks,$(APP)))))
APP_BUNDLE ?= $(if $(filter studio,$(APP)),LuaStudio,$(APP))
# Apps that support both iPhone and iPad development builds.
ifneq ($(filter studio adventure-arena clipjoin stocks,$(APP)),)
DEVICE_FAMILY ?= 1,2
else
DEVICE_FAMILY ?= 2
endif
FILE_SHARING ?= 1
endif
DEPLOY_DEVICE := $(if $(filter iPhone,$(DEVICE_TYPE)),$(DEVICE),$(IPAD_DEVICE))
SDK_PATH := $(shell xcrun --sdk $(SDK) --show-sdk-path)
MIN_SUFFIX := $(if $(filter-out 26.5,$(IOS_MIN)),-ios$(IOS_MIN))
ROOT := build/ipad/$(SDK)-$(ARCH)$(MIN_SUFFIX)$(if $(filter photos,$(APP)),-photos)
# Simulator entitlements are linked into the executable for this bundle ID.
RUNTIME := $(ROOT)/$(if $(or $(filter iphonesimulator,$(SDK)),$(filter photos,$(APP))),$(BUNDLE_ID)/)LuaStudio
BUNDLE ?= $(ROOT)/$(APP_BUNDLE).app
WORKSPACE_APP ?=
LUA := vendor/lua-5.4.8/src
LUA_SOURCES := $(filter-out $(LUA)/lua.c $(LUA)/luac.c,$(wildcard $(LUA)/*.c))
OBJECTS := $(patsubst $(LUA)/%.c,$(ROOT)/lua/%.o,$(LUA_SOURCES))
MIN_FLAG := $(if $(filter iphoneos,$(SDK)),-miphoneos-version-min,-mios-simulator-version-min)=$(IOS_MIN)
FLAGS := -isysroot $(SDK_PATH) -arch $(ARCH) $(MIN_FLAG) -O2 -g -Wall -DLUA_USE_IOS -I$(LUA)
HOST := $(wildcard ios/LuaRuntime/*.m)
FRAGMENTS := $(shell find src/uikit src/shared -name '*.m')
NATIVE_SOURCES := $(HOST) src/uikit_module.m src/plugins/git/Git.c src/plugins/speech/Speech.m
ifeq ($(APP),photos)
PHOTOS_DIR := src/plugins/photos
PHOTOS_BUILD := $(ROOT)/native/$(PHOTOS_DIR)
PHOTOS_SWIFT_SOURCES := $(wildcard $(PHOTOS_DIR)/*.swift)
PHOTOS_SWIFT_OBJECT := $(PHOTOS_BUILD)/PhotosCore.o
PHOTOS_SWIFT_HEADER := $(PHOTOS_BUILD)/PhotosCore-Swift.h
SWIFT_TARGET := $(ARCH)-apple-ios$(IOS_MIN)$(if $(filter iphonesimulator,$(SDK)),-simulator)
NATIVE_SOURCES += $(PHOTOS_DIR)/Photos.m
endif
NATIVE_OBJECTS := $(addprefix $(ROOT)/native/,$(addsuffix .o,$(basename $(NATIVE_SOURCES))))
# libgit2 for the Git module, which the host preloads (src/plugins/git).
LIBGIT2 := build/libgit2/$(SDK)-$(ARCH)$(MIN_SUFFIX)/libgit2.a
$(LIBGIT2): scripts/libgit2/libgit2.mk scripts/libgit2/git2_features.h scripts/libgit2/pcre2_config.h
	$(MAKE) -j$(shell getconf _NPROCESSORS_ONLN) -f scripts/libgit2/libgit2.mk SDK=$(SDK) ARCH=$(ARCH) IOS_MIN=$(IOS_MIN) OUT=$(@D)
FRAMEWORKS := -lz -framework UIKit -framework Foundation -framework CoreGraphics \
	-framework CoreText \
	-framework QuartzCore -framework Symbols -framework UserNotifications -framework Security -framework WebKit -framework SceneKit -framework GameController \
	-framework UniformTypeIdentifiers -framework AVFoundation -framework AVKit -framework PhotosUI -framework CoreImage -framework CoreMedia -framework Speech -framework GameKit
ifeq ($(SDK),iphonesimulator)
SIM_ENTITLEMENTS := $(ROOT)/$(BUNDLE_ID).entitlements.plist
SIM_DER := $(SIM_ENTITLEMENTS:.plist=.der)
SIM_LINK_ARGS := -sectcreate __TEXT __entitlements $(SIM_ENTITLEMENTS) \
	-sectcreate __TEXT __ents_der $(SIM_DER)
SIM_LINK_FLAGS := $(foreach arg,$(SIM_LINK_ARGS),-Xlinker $(arg))
$(SIM_ENTITLEMENTS): scripts/ipad/simulator_entitlements.py $(APP_ENTITLEMENTS)
	@mkdir -p $(@D)
	python3 $< --identifier $(BUNDLE_ID) --out $@ $(if $(APP_ENTITLEMENTS),--entitlements "$(APP_ENTITLEMENTS)")
$(SIM_DER): $(SIM_ENTITLEMENTS)
	derq query -f xml -i $< -o $@
endif
ifeq ($(filter $(SDK),iphoneos iphonesimulator),)
$(error SDK must be iphoneos or iphonesimulator)
endif
.PHONY: app deploy run
$(ROOT)/lua/%.o: $(LUA)/%.c scripts/ipad/build.mk
	@mkdir -p $(@D)
	@xcrun --sdk $(SDK) clang $(FLAGS) -c $< -o $@
build/generated/UIKit.lua.h: lua/embedded/UIKit.lua
	@mkdir -p $(@D)
	xxd -i -n UIKit_lua $< $@
$(ROOT)/native/%.o: %.m ios/LuaRuntime/LuaRuntime.h $(FRAGMENTS) build/generated/UIKit.lua.h scripts/ipad/build.mk
	@mkdir -p $(@D)
	xcrun --sdk $(SDK) clang $(FLAGS) -fobjc-arc -Iios/LuaRuntime -Isrc -Ibuild -Ivendor/libgit2/include -c $< -o $@
$(ROOT)/native/%.o: %.c scripts/ipad/build.mk
	@mkdir -p $(@D)
	xcrun --sdk $(SDK) clang $(FLAGS) -Ivendor/libgit2/include -c $< -o $@
ifeq ($(APP),photos)
FLAGS += -DLUA_PHOTOS=1
FLAGS += -Werror=unguarded-availability
$(PHOTOS_BUILD)/Photos.o: FLAGS += -I$(PHOTOS_BUILD)
$(PHOTOS_BUILD)/Photos.o: $(PHOTOS_SWIFT_HEADER)

$(ROOT)/native/%/PhotosCore.o $(ROOT)/native/%/PhotosCore-Swift.h: $(PHOTOS_SWIFT_SOURCES) scripts/ipad/build.mk
	@mkdir -p $(@D)
	xcrun --sdk $(SDK) swiftc -sdk $(SDK_PATH) -target $(SWIFT_TARGET) -O -g \
		-module-cache-path $(ROOT)/module-cache -module-name PhotosCore -parse-as-library -whole-module-optimization -emit-object \
		-emit-objc-header-path $(PHOTOS_SWIFT_HEADER) -o $(PHOTOS_SWIFT_OBJECT) $(PHOTOS_SWIFT_SOURCES)
endif

$(RUNTIME): $(OBJECTS) $(NATIVE_OBJECTS) $(PHOTOS_SWIFT_OBJECT) $(LIBGIT2) scripts/ipad/build.mk $(SIM_ENTITLEMENTS) $(SIM_DER)
	@mkdir -p $(@D)
ifeq ($(APP),photos)
	xcrun --sdk $(SDK) swiftc -sdk $(SDK_PATH) -target $(SWIFT_TARGET) \
		$(NATIVE_OBJECTS) $(PHOTOS_SWIFT_OBJECT) $(OBJECTS) $(LIBGIT2) $(FRAMEWORKS) \
		-framework Photos -framework BackgroundTasks $(SIM_LINK_FLAGS) -o $@
else
	xcrun --sdk $(SDK) clang $(FLAGS) $(NATIVE_OBJECTS) $(OBJECTS) $(LIBGIT2) $(FRAMEWORKS) $(SIM_LINK_FLAGS) -o $@
endif
app: $(RUNTIME)
	python3 scripts/ipad/bundle.py --binary $< --bundle $(BUNDLE) --sdk $(SDK) \
		--identifier $(BUNDLE_ID) --minimum $(IOS_MIN) --app "$(APP_DIR)" \
		--entry "$(APP_ENTRY)" --display-name "$(APP_DISPLAY_NAME)" \
		--device-family $(DEVICE_FAMILY) $(if $(filter 1,$(FILE_SHARING)),--file-sharing) \
		$(if $(WORKSPACE_APP),--workspace-app "$(WORKSPACE_APP)") \
		$(foreach overlay,$(OVERLAY),--overlay $(overlay))
ifeq ($(SDK),iphonesimulator)
	codesign --force --sign - $(BUNDLE)
endif
run: app
	python3 scripts/ipad/deploy.py --simulator --device-type "$(DEVICE_TYPE)" --bundle $(BUNDLE) $(if $(DEPLOY_DEVICE),--device "$(DEPLOY_DEVICE)")
deploy: app
	@test "$(SDK)" = iphoneos || { echo 'Deploy requires SDK=iphoneos'; exit 1; }
	python3 scripts/ipad/deploy.py --device-type "$(DEVICE_TYPE)" --bundle $(BUNDLE) $(if $(DEPLOY_DEVICE),--device "$(DEPLOY_DEVICE)") $(if $(TEAM),--team "$(TEAM)") $(if $(PROFILE),--profile "$(PROFILE)") $(if $(APP_ENTITLEMENTS),--entitlements "$(APP_ENTITLEMENTS)")
