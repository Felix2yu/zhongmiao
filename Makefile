# 众妙（Zhongmiao）—— 目标约定见 Felix2yu/.github/docs/makefile.md
# XcodeGen 工程（project.yml 是事实来源）+ SwiftPM 核心包；无 Dockerfile，docker 按 NO_DOCKER 豁免。
PROJECT := Zhongmiao.xcodeproj
DERIVED := .build/derived
FORMAT_PATHS := Sources UITests Packages/ZhongmiaoCore/Sources Packages/ZhongmiaoCore/Tests

.PHONY: help generate build dev test lint lint-strict fmt clean

help:
	@echo "make generate    xcodegen generate（project.yml → $(PROJECT)）"
	@echo "make build       生成工程并编译 iOS 模拟器目标"
	@echo "make dev         生成工程后用 Xcode 打开"
	@echo "make test        核心包单元测试（Packages/ZhongmiaoCore）"
	@echo "make lint        编译期类型检查（iOS 模拟器 + macOS 双端构建）"
	@echo "make lint-strict 追加 xcrun swift-format lint --strict（存量告警未清零）"
	@echo "make fmt         xcrun swift-format format -i 写回"
	@echo "make clean       删除 .build 产物"

generate:
	xcodegen generate

build: generate
	xcodebuild \
		-project $(PROJECT) \
		-scheme Zhongmiao \
		-sdk iphonesimulator \
		-destination 'generic/platform=iOS Simulator' \
		-derivedDataPath $(DERIVED) \
		CODE_SIGNING_ALLOWED=NO \
		build

dev: generate
	open $(PROJECT)

test:
	swift test --package-path Packages/ZhongmiaoCore

lint: build
	xcodebuild \
		-project $(PROJECT) \
		-scheme ZhongmiaoMac \
		-destination 'generic/platform=macOS' \
		-derivedDataPath $(DERIVED) \
		CODE_SIGNING_ALLOWED=NO \
		build

lint-strict: lint
	xcrun swift-format lint -r --strict $(FORMAT_PATHS)

fmt:
	xcrun swift-format format -i -r $(FORMAT_PATHS)

clean:
	rm -rf .build
