CC ?= clang
CFLAGS ?= -std=c11 -Wall -Wextra -Werror -O2 -Isrc

.PHONY: all macos test clean

all: macos

macos:
	@chmod +x scripts/build_macos.sh
	@./scripts/build_macos.sh

test:
	@mkdir -p build
	$(CC) $(CFLAGS) src/BSBCoreC.c tests/test_core_logic.c -lm -o build/test_core_logic
	./build/test_core_logic

clean:
	rm -rf build dist
