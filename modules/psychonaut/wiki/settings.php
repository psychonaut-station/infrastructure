<?php

if ( !defined( 'MEDIAWIKI' ) ) {
	exit;
}

# Name of the project namespace (4): Psychonaut_Station_Wiki:Hakkında
$wgMetaNamespace = "Psychonaut_Station_Wiki";

# Read the title from the path (/index.php/Anasayfa)
$wgUsePathInfo = true;
# Pages at the root, not /index.php?title=
$wgArticlePath = "/$1";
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

# No email at all, also no password reset by email
$wgEnableEmail = false;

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

## Extension settings

# Columns ShowRealUsernames adds to Special:ListUsers for those with showrealname;
# the default is real name, username and email
$wgShowRealUsernamesFields = [ ];

## Skin options

$wgDefaultSkin = "vector-2022";

# Night mode (dark theme) offered to everyone
$wgVectorNightMode['beta'] = true;
$wgVectorNightMode['logged_in'] = true;
$wgVectorNightMode['logged_out'] = true;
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

# PHP deprecation notices left out of the logs
error_reporting(E_ALL & ~E_DEPRECATED & ~E_USER_DEPRECATED);

# Blocked users can't log in, not only not edit
$wgBlockDisablesLogin = true;

## Permissions

## List of permissions and groups
## https://www.mediawiki.org/wiki/Manual:User_rights#List_of_permissions
## A user has the rights of all their groups, false here doesn't take a right
## another group gives.

## Everyone

# Register (accounts are made by sysops and wiki masters)
$wgGroupPermissions['*']['createaccount'] = false;
# Edit pages
$wgGroupPermissions['*']['edit'] = false;
# Create talk pages
$wgGroupPermissions['*']['createtalk'] = false;
# Change preferences
$wgGroupPermissions['*']['editmyoptions'] = false;
# Change one's real name and email
$wgGroupPermissions['*']['editmyprivateinfo'] = false;
# See one's real name and email
$wgGroupPermissions['*']['viewmyprivateinfo'] = false;
# See AbuseFilter's log (Special:AbuseLog)
$wgGroupPermissions['*']['abusefilter-log'] = false;
# See AbuseFilter's filters
$wgGroupPermissions['*']['abusefilter-view'] = false;

## Users

# Create talk pages, given by both * and user by default
$wgGroupPermissions['user']['createtalk'] = false;
# Change preferences
$wgGroupPermissions['user']['editmyoptions'] = true;
# Personal CSS, JS and JSON (User:Name/common.css...)
$wgGroupPermissions['user']['editmyusercss'] = false;
$wgGroupPermissions['user']['editmyuserjs'] = false;
$wgGroupPermissions['user']['editmyuserjson'] = false;

## Sysops

# See AbuseFilter's log and filters
$wgGroupPermissions['sysop']['abusefilter-log'] = true;
$wgGroupPermissions['sysop']['abusefilter-view'] = true;

## Wiki Master

# Create accounts
$wgGroupPermissions['wiki-master']['createaccount'] = true;
# Block users (disable their accounts)
$wgGroupPermissions['wiki-master']['block'] = true;
# Delete pages
$wgGroupPermissions['wiki-master']['delete'] = true;
# See deleted pages' history
$wgGroupPermissions['wiki-master']['deletedhistory'] = true;
# See deleted pages' text
$wgGroupPermissions['wiki-master']['deletedtext'] = true;
# Edit MediaWiki: (e.g. MediaWiki:Sidebar, not the site's CSS and JS)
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
# See AbuseFilter's log and filters
$wgGroupPermissions['wiki-master']['abusefilter-log'] = true;
$wgGroupPermissions['wiki-master']['abusefilter-view'] = true;
