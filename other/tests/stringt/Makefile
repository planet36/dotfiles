# SPDX-FileCopyrightText: Steven Ward
# SPDX-License-Identifier: MPL-2.0

CPPFLAGS += -MMD -MP
#CFLAGS +=
#CXXFLAGS +=
#LDFLAGS +=
#LDLIBS +=

SRCS = $(wildcard *.c)

# Each source file is its own test program.  It is built as both C and C++ because the headers
# under test have code that only a C++ compiler sees.
BINS = $(SRCS:.c=-c.out) $(SRCS:.c=-cpp.out)
DEPS = $(BINS:.out=.d)

all: $(BINS)

%-c.out: %.c
	$(CC) $(CPPFLAGS) $(CFLAGS) $(LDFLAGS) $< -o $@ $(LDLIBS)

%-cpp.out: %.c
	$(CXX) $(CPPFLAGS) $(CXXFLAGS) $(LDFLAGS) -x c++ $< -o $@ $(LDLIBS)

check: $(BINS)
	for bin in $^; do ./$$bin || exit; done

clean:
	@$(RM) --verbose -- $(BINS) $(DEPS)

lint:
	-clang-tidy --quiet $(SRCS) -- $(CPPFLAGS) $(CFLAGS)

# https://www.gnu.org/software/make/manual/make.html#Phony-Targets
.PHONY: all check clean lint

# https://www.gnu.org/software/make/manual/html_node/Special-Targets.html#index-removing-targets-on-failure
.DELETE_ON_ERROR:

-include $(DEPS)
