<?php

if ( !defined( 'MEDIAWIKI' ) ) {
	exit;
}

# Name of the project namespace (4): Psychonaut_Station_Wiki:Hakkında
$wgMetaNamespace = "Psychonaut_Station_Wiki";

# Pages at the root, not /index.php?title=
$wgArticlePath = "/$1";
# Read the title from the path (/index.php/Anasayfa)
$wgUsePathInfo = true;

# Actions at /edit/Anasayfa instead of ?action=edit
$actions = [
	'view', 'edit', 'watch', 'unwatch', 'delete',
	'revert', 'rollback', 'protect', 'unprotect', 'markpatrolled',
	'render', 'submit', 'history', 'purge', 'info'
];
foreach ( $actions as $action ) {
	$wgActionPaths[$action] = "/$action/$1";
}
unset( $actions );

## Email

# No email at all, also no password reset by email
$wgEnableEmail = false;
# Users can't email each other
$wgEnableUserEmail = false; # UPO
# Sender addresses, unused without email
$wgEmergencyContact = "";
$wgPasswordSender = "";
# No notification emails for talk page or watchlist changes
$wgEnotifUserTalk = false; # UPO
$wgEnotifWatchlist = false; # UPO
# No address confirmation before using email
$wgEmailAuthentication = false;

# Sends no usage statistics to mediawiki.org
$wgPingback = false;

# Content and default interface language
$wgLanguageCode = "tr";
# Times shown in Istanbul time (stored in UTC)
$wgLocaltimezone = "Europe/Istanbul";

## Namespaces

define( 'NS_CORPUS', 3000 );
define( 'NS_CORPUS_TALK', 3001 );

$wgExtraNamespaces[NS_CORPUS] = 'Külliyat';
$wgExtraNamespaces[NS_CORPUS_TALK] = 'Külliyat_talk';

# Its pages count as articles (statistics, random page)
$wgContentNamespaces[] = NS_CORPUS;
# Searched without ticking it
$wgNamespacesToBeSearchedDefault[NS_CORPUS] = true;
# Its talk pages can't be transcluded into other pages
$wgNonincludableNamespaces[] = NS_CORPUS_TALK;

## Extension settings

# Columns ShowRealUsernames adds to Special:ListUsers for those with showrealname;
# the default is real name, username and email
$wgShowRealUsernamesFields = [];

## Skin options

$wgDefaultSkin = "vector-2022";

# Night mode (dark theme) offered to everyone
$wgVectorNightMode['beta'] = true;
$wgVectorNightMode['logged_out'] = true;
$wgVectorNightMode['logged_in'] = true;
# Language button in the main page's header
$wgVectorLanguageInMainPageHeader = true;

# Light theme by default
$wgDefaultUserOptions['vector-theme'] = 'day';
# Main menu in the sidebar (the default)
$wgDefaultUserOptions['vector-main-menu-pinned'] = 1;
# Page tools in a dropdown, not the sidebar
$wgDefaultUserOptions['vector-page-tools-pinned'] = 0;
# Table of contents in the sidebar (the default)
$wgDefaultUserOptions['vector-toc-pinned'] = 1;
# Appearance menu in a dropdown, not the sidebar
$wgDefaultUserOptions['vector-appearance-pinned'] = 0;
# Full width, the default is limited ("standart")
$wgDefaultUserOptions['vector-limited-width'] = 0;

## Error reporting

# PHP deprecation notices left out of the logs
error_reporting(E_ALL & ~E_DEPRECATED & ~E_USER_DEPRECATED);

# No warnings for deprecated MediaWiki calls (the default)
$wgDevelopmentWarnings = false;

# Special:BotPasswords, separate passwords for API tools (the default)
$wgEnableBotPasswords = true;
# Blocked users can't log in, not only not edit
$wgBlockDisablesLogin = true;

## Permissions

## List of permissions and groups
## https://www.mediawiki.org/wiki/Manual:User_rights#List_of_permissions
## A user has the rights of all their groups, false here doesn't take a right
## another group gives.

## Everyone

# View pages
$wgGroupPermissions['*']['read'] = true;
# Register (accounts are made by sysops and wiki masters)
$wgGroupPermissions['*']['createaccount'] = false;
# Create pages
$wgGroupPermissions['*']['createpage'] = false;
# Create talk pages
$wgGroupPermissions['*']['createtalk'] = false;
# Edit pages
$wgGroupPermissions['*']['edit'] = false;
# Change preferences
$wgGroupPermissions['*']['editmyoptions'] = false;
# Change one's real name and email
$wgGroupPermissions['*']['editmyprivateinfo'] = false;
# Edit the watchlist
$wgGroupPermissions['*']['editmywatchlist'] = false;
# See one's real name and email
$wgGroupPermissions['*']['viewmyprivateinfo'] = false;
# See the watchlist
$wgGroupPermissions['*']['viewmywatchlist'] = false;
# See AbuseFilter's log (Special:AbuseLog)
$wgGroupPermissions['*']['abusefilter-log'] = false;
# See AbuseFilter's filters
$wgGroupPermissions['*']['abusefilter-view'] = false;
# See real names (ShowRealUsernames)
$wgGroupPermissions['*']['showrealname'] = false;

## Users

# View pages
$wgGroupPermissions['user']['read'] = true;
# Tag one's own edits
$wgGroupPermissions['user']['applychangetags'] = true;
# Create pages
$wgGroupPermissions['user']['createpage'] = true;
# Create talk pages
$wgGroupPermissions['user']['createtalk'] = false;
# Edit pages
$wgGroupPermissions['user']['edit'] = true;
# Mark edits as minor
$wgGroupPermissions['user']['minoredit'] = true;
# Move (rename) pages
$wgGroupPermissions['user']['move'] = true;
# Move category pages
$wgGroupPermissions['user']['move-categorypages'] = true;
# Move user pages themselves (subpages are still allowed)
$wgGroupPermissions['user']['move-rootuserpages'] = false;
# Move a page's subpages with it
$wgGroupPermissions['user']['move-subpages'] = true;
# Move files
$wgGroupPermissions['user']['movefile'] = true;
# Upload a new version of an existing file
$wgGroupPermissions['user']['reupload'] = true;
# Upload over a file from a shared repository
$wgGroupPermissions['user']['reupload-shared'] = true;
# Email other users
$wgGroupPermissions['user']['sendemail'] = false;
# Upload files
$wgGroupPermissions['user']['upload'] = true;
# Add and remove tags on existing edits
$wgGroupPermissions['user']['changetags'] = true;
# Change preferences
$wgGroupPermissions['user']['editmyoptions'] = true;
# Change a page's content model (wikitext, JSON, CSS...), by default sysops only
$wgGroupPermissions['user']['editcontentmodel'] = true;
# Personal CSS, JS and JSON (User:Name/common.css...)
$wgGroupPermissions['user']['editmyusercss'] = false;
$wgGroupPermissions['user']['editmyuserjs'] = false;
$wgGroupPermissions['user']['editmyuserjson'] = false;

## Bots

# Inherit the user group's rights
$wgGroupPermissions['bot'] = $wgGroupPermissions['user'];
# Edit semi-protected pages
$wgGroupPermissions['bot']['editsemiprotected'] = true;
# Own edits marked as patrolled
$wgGroupPermissions['bot']['autopatrol'] = true;
# Higher API limits
$wgGroupPermissions['bot']['apihighlimits'] = true;
# Treated as autoconfirmed
$wgGroupPermissions['bot']['autoconfirmed'] = true;
# Edits hidden from recent changes by default
$wgGroupPermissions['bot']['bot'] = true;
# Minor talk page edits don't notify the page's user
$wgGroupPermissions['bot']['nominornewtalk'] = true;
# Move pages without leaving a redirect
$wgGroupPermissions['bot']['suppressredirect'] = true;

## Sysops

# Create accounts
$wgGroupPermissions['sysop']['createaccount'] = true;
# Change preferences
$wgGroupPermissions['sysop']['editmyoptions'] = true;
# See real names (ShowRealUsernames)
$wgGroupPermissions['sysop']['showrealname'] = true;
# See AbuseFilter's log and filters
$wgGroupPermissions['sysop']['abusefilter-log'] = true;
$wgGroupPermissions['sysop']['abusefilter-view'] = true;

## Wiki Master

# Inherit the user group's rights
$wgGroupPermissions['wiki-master'] = $wgGroupPermissions['user'];
# Block users
$wgGroupPermissions['wiki-master']['block'] = true;
# Create accounts
$wgGroupPermissions['wiki-master']['createaccount'] = true;
# Delete pages
$wgGroupPermissions['wiki-master']['delete'] = true;
# See deleted pages' history
$wgGroupPermissions['wiki-master']['deletedhistory'] = true;
# See deleted pages' text
$wgGroupPermissions['wiki-master']['deletedtext'] = true;
# Edit MediaWiki: (i.e MediaWiki:Sidebar, not the site's CSS and JS)
$wgGroupPermissions['wiki-master']['editinterface'] = true;
# Edit fully protected pages
$wgGroupPermissions['wiki-master']['editprotected'] = true;
# Mark others' edits as patrolled
$wgGroupPermissions['wiki-master']['patrol'] = true;
# Protect pages
$wgGroupPermissions['wiki-master']['protect'] = true;
# Revert a user's last edits in one click
$wgGroupPermissions['wiki-master']['rollback'] = true;
# Move pages without leaving a redirect
$wgGroupPermissions['wiki-master']['suppressredirect'] = true;
# Restore deleted pages
$wgGroupPermissions['wiki-master']['undelete'] = true;
# Search deleted pages
$wgGroupPermissions['wiki-master']['browsearchive'] = true;
# See real names (ShowRealUsernames)
$wgGroupPermissions['wiki-master']['showrealname'] = true;
# See AbuseFilter's log and filters
$wgGroupPermissions['wiki-master']['abusefilter-log'] = true;
$wgGroupPermissions['wiki-master']['abusefilter-view'] = true;
