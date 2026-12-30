# SPDX-FileCopyrightText: Steven Ward
# SPDX-License-Identifier: MPL-2.0

check:
	bash test.bash

lint:
	shellcheck test.bash
	shellharden --check test.bash

# https://www.gnu.org/software/make/manual/make.html#Phony-Targets
.PHONY: check lint
