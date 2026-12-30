#!/bin/sh

set -e
set -u

# Install dependencies
brew bundle

# Create symlinks
sh ./create-links.sh

# CPAN modules for the agent tools (agents/bin), pinned in agents/cpanfile.snapshot.
# Rerun this after upgrading Perl.
(cd agents && mise exec perl@5.44 -- caravan install --frozen --local)
