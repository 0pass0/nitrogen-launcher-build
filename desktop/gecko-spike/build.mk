# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/.

# Called by `mach package`. Runs the packager in installer/.
package:
	@$(MAKE) -C nitrogen-spike/installer
