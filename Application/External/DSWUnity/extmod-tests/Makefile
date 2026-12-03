CC     ?= cc
CFLAGS ?= -std=c11 -Wall -Wextra -Werror -I../Cofi
TARGET  = test_guard
SRC     = test_guard.c ../Cofi/extmod_guard.c

all: $(TARGET)

$(TARGET): $(SRC) ../Cofi/extmod_guard.h
	$(CC) $(CFLAGS) $(SRC) -o $@

run: $(TARGET)
	./$(TARGET)

clean:
	rm -f $(TARGET) $(TARGET).exe eg_cache_test.txt

.PHONY: all run clean
