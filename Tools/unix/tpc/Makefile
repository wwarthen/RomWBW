#
# tpc: batch front end for Turbo Pascal 3.01A under zxcc, for linux and osx
#
UNAME := $(shell uname)

DEST = ../../$(UNAME)
CFLAGS = -O2 -Wall -Wextra

all: tpc $(DEST)
	cp -p tpc $(DEST)

$(DEST):
	mkdir -p $(DEST)

clean:
	-rm -f tpc

tpc: tpc.c
	$(CC) $(CFLAGS) -o tpc tpc.c
