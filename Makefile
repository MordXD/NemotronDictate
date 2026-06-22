.PHONY: build run app cli install-cli uninstall-cli clean

APP_NAME = NemotronDictate
CLI_NAME = NemotronDictateCLI
INSTALL_DIR = $(HOME)/.local/bin
BUNDLE_ID = com.gelman.NemotronDictate
BUILD_DIR = .build
RELEASE_BIN = $(BUILD_DIR)/release/$(APP_NAME)
CLI_RELEASE_BIN = $(BUILD_DIR)/release/$(CLI_NAME)
APP_BUNDLE = $(APP_NAME).app
RESOURCES = Resources

build:
	swift build

run: build
	swift run

cli:
	swift run $(CLI_NAME)

$(RELEASE_BIN):
	swift build -c release --product $(APP_NAME)

$(CLI_RELEASE_BIN):
	swift build -c release --product $(CLI_NAME)

app: $(RELEASE_BIN)
	@rm -rf $(APP_BUNDLE)
	@mkdir -p $(APP_BUNDLE)/Contents/MacOS
	@mkdir -p $(APP_BUNDLE)/Contents/Resources
	@cp $(RELEASE_BIN) $(APP_BUNDLE)/Contents/MacOS/$(APP_NAME)
	@cp $(RESOURCES)/Info.plist $(APP_BUNDLE)/Contents/Info.plist
	@cp $(RESOURCES)/NemotronDictate.entitlements $(APP_BUNDLE)/Contents/Resources/
	@chmod +x $(APP_BUNDLE)/Contents/MacOS/$(APP_NAME)
	@codesign --force --deep --sign - --entitlements $(RESOURCES)/NemotronDictate.entitlements $(APP_BUNDLE)
	@echo "Built $(APP_BUNDLE)"

install-cli: $(CLI_RELEASE_BIN)
	@echo "Installing $(CLI_NAME) to $(INSTALL_DIR)/nemotron"
	@install -d $(INSTALL_DIR)
	@install $(CLI_RELEASE_BIN) $(INSTALL_DIR)/nemotron
	@echo "Installed. Run 'nemotron --help' to get started."

uninstall-cli:
	@rm -f $(INSTALL_DIR)/nemotron
	@echo "Uninstalled nemotron from $(INSTALL_DIR)"

clean:
	rm -rf $(APP_BUNDLE) $(BUILD_DIR)
