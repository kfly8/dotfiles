#!/usr/bin/env perl
# Run with: prove config/herdr-app/t
use strict;
use warnings;
use utf8;

use Cwd qw(abs_path);
use File::Basename qw(dirname);
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use JSON::PP ();
use Test::More;

plan skip_all => 'needs Neovim' if system('command -v nvim >/dev/null') != 0;

my $script = abs_path(dirname(__FILE__) . '/../mods/edited/icons.lua');
my $dir    = abs_path(tempdir(CLEANUP => 1));

# In place of the plugin.
make_path("$dir/lua");
open my $plugin, '>:encoding(UTF-8)', "$dir/lua/nvim-web-devicons.lua" or die $!;
print {$plugin} <<'LUA';
local default = { icon = '?', color = '#111111', name = 'Default' }
return {
  get_icons = function() return { default, pm = { icon = '駱', color = '#222222', name = 'Pm' } } end,
  get_default_icon = function() return default end,
}
LUA
close $plugin or die $!;

sub icons {
    open my $fh, '-|', 'nvim', '--clean', '--headless', '--cmd', 'set eventignore=all', @_,
        '-c', 'hi Directory guifg=#333333', '-c', "luafile $script", '-c', 'qa!' or die $!;
    local $/;
    my $out = <$fh> // '';
    close $fh;
    return $out;
}

is_deeply(JSON::PP->new->utf8->decode(icons('--cmd', "set rtp+=$dir")),
    { icons => { pm => [ '駱', '#222222' ] }, file => [ '?', '#111111' ], folder => '#333333' });

done_testing;
