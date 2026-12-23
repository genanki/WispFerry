# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# ARM64 macOS, no external packages or downloads.
SWIFTC ?= xcrun swiftc
FLAGS := -parse-as-library -swift-version 6 -target arm64-apple-macosx26.4 -module-cache-path .build/modules
SOURCES := $(sort $(wildcard Sources/*.swift))

.PHONY: test build preview package
test: .build/check-session .build/check-ui
	.build/check-session
	.build/check-ui --checks-only

preview: .build/check-ui
	.build/check-ui library transfer

build: .build/WispFerry

package: build
	bash Packaging/package.sh

.build:
	mkdir -p .build

.build/WispFerry: $(SOURCES) Makefile | .build
	$(SWIFTC) $(FLAGS) -Osize -whole-module-optimization -num-threads 2 -file-prefix-map "$(CURDIR)"=. -debug-prefix-map "$(CURDIR)"=. -Xlinker -dead_strip $(SOURCES) -o $@

.build/check-ui: $(SOURCES) Tests/Preview.swift Makefile | .build
	$(SWIFTC) $(FLAGS) -DTESTING $(SOURCES) Tests/Preview.swift -o $@

.build/check-session: $(SOURCES) Labs/SessionState.swift Tests/SessionChecks.swift Tests/LibraryChecks.swift Makefile | .build
	$(SWIFTC) $(FLAGS) -DTESTING $(filter %.swift,$^) -o $@
