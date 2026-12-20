#!/bin/sh

set -e
set -u

# Install dependencies
brew bundle

# Create symlinks
sh ./create-links.sh

# CPAN modules for the agent tools (agents/bin), pinned in agents/cpanfile.snapshot.
# Rerun `carmel install` in agents/ after upgrading Perl.
cpanm -q -n Carmel
(cd agents && carmel install)
