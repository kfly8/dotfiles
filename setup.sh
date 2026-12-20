#!/bin/sh

set -e
set -u

# Install dependencies
brew bundle

# Create symlinks
sh ./create-links.sh

# CPAN modules for the agent tools (agents/bin), into agents/local/<perl version>.
# The tools also install them on their first run after a Perl upgrade.
perl -Iagents/lib -MAgentTools::Local -e 1
