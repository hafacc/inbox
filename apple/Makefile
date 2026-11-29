.PHONY: generate generate-shared-data build test lint

generate:
	xcodegen generate --use-cache

generate-shared-data:
	python3 InboxCore/scripts/generate-shared-data.py ../shared InboxCore/Sources/InboxCore

build: generate
	xcodebuild -project Inbox.xcodeproj -scheme Inbox -destination 'platform=iOS Simulator,name=iPhone 18 Pro' build

test: generate
	cd InboxCore && swift test
	xcodebuild -project Inbox.xcodeproj -scheme Inbox -destination 'platform=iOS Simulator,name=iPhone 18 Pro' test

# .github/workflows/apple-tests.yml runs the same command
lint:
	swift format lint --recursive --strict App InboxTests InboxUITests InboxCore/Sources InboxCore/Tests InboxCore/Package.swift
