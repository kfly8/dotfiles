#!/bin/sh

set -e
set -u

# Install dependencies
brew bundle

# Create symlinks
sh ./create-links.sh

# CPAN modules for the agent tools (agents/bin). Needs the Perl from mise and cpm.
cpm install -L agents/local --cpanfile agents/cpanfile
