# WireGuard for macOS — Developer ID / System Extension 构建辅助
.PHONY: help debug release signed verify uninstall clean

help:
	@echo "make debug     本地未签名 Debug 构建（验证编译）"
	@echo "make release   本地未签名 Release 构建"
	@echo "make signed    构建 + Developer ID 签名 + 公证（需 DEVELOPMENT_TEAM / APP_ID_MACOS）"
	@echo "make verify    安装后自检"
	@echo "make uninstall 卸载 App 与系统扩展"
	@echo "make clean     清理本地构建产物"

debug:
	./scripts/build-local.sh Debug

release:
	./scripts/build-local.sh Release

signed:
	./scripts/build-developer-id.sh

verify:
	./scripts/verify-install.sh

uninstall:
	./scripts/uninstall.sh

clean:
	xcodebuild -project WireGuard.xcodeproj -scheme WireGuardmacOS -derivedDataPath build clean || true
	xcodebuild -project WireGuard.xcodeproj -scheme WireGuardmacOS -derivedDataPath build-local clean || true
	@echo "已清理构建产物（目录仍保留）"
