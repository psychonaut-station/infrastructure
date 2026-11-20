<?php

if ( !defined( 'MEDIAWIKI' ) ) {
	exit;
}

$wgMetaNamespace = "Psychonaut_Station_Wiki";

## Short URLs: wiki.ss13.tr/Anasayfa
$wgArticlePath = "/$1";
$wgUsePathInfo = true;

$actions = [
	'view', 'edit', 'watch', 'unwatch', 'delete',
	'revert', 'rollback', 'protect', 'unprotect', 'markpatrolled',
	'render', 'submit', 'history', 'purge', 'info'
];

foreach ( $actions as $action ) {
	$wgActionPaths[$action] = "/$action/$1";
}

## Email
$wgEnableEmail = false;
$wgEnableUserEmail = false; # UPO
$wgEmergencyContact = "";
$wgPasswordSender = "";
$wgEnotifUserTalk = false; # UPO
$wgEnotifWatchlist = false; # UPO
$wgEmailAuthentication = false;

$wgPingback = false;

$wgLanguageCode = "tr";
$wgLocaltimezone = "Europe/Istanbul";

$wgDefaultSkin = "vector-2022";

## Namespaces

define( 'NS_KULLIYAT', 3000 );
define( 'NS_KULLIYAT_TALK', 3001 );

$wgExtraNamespaces[NS_KULLIYAT] = 'Külliyat';
$wgExtraNamespaces[NS_KULLIYAT_TALK] = 'Külliyat_talk';

$wgContentNamespaces[] = NS_KULLIYAT;
$wgNamespacesToBeSearchedDefault[NS_KULLIYAT] = true;
$wgNonincludableNamespaces[] = NS_KULLIYAT_TALK;

## Extension settings

$wgShowRealUsernamesFields = [];

## Skin options

$wgVectorNightMode['beta'] = true;
$wgVectorNightMode['logged_out'] = true;
$wgVectorNightMode['logged_in'] = true;
$wgVectorLanguageInMainPageHeader = true;

$wgDefaultUserOptions['vector-theme'] = 'day';
$wgDefaultUserOptions['vector-main-menu-pinned'] = 1;
$wgDefaultUserOptions['vector-page-tools-pinned'] = 0;
$wgDefaultUserOptions['vector-toc-pinned'] = 1;
$wgDefaultUserOptions['vector-appearance-pinned'] = 0;
$wgDefaultUserOptions['vector-limited-width'] = 0;

## Error reporting

error_reporting(E_ALL & ~E_DEPRECATED & ~E_USER_DEPRECATED);

$wgDevelopmentWarnings = false;
$wgEnableBotPasswords = true;
$wgBlockDisablesLogin = true;

## Permissions

## List of permissions and groups
## https://www.mediawiki.org/wiki/Manual:User_rights#List_of_permissions

## ALL

# Reading
$wgGroupPermissions['*']['read'] = true;
# Editing
$wgGroupPermissions['*']['createaccount'] = false;
$wgGroupPermissions['*']['createpage'] = false;
$wgGroupPermissions['*']['createtalk'] = false;
$wgGroupPermissions['*']['edit'] = false;
# Management
$wgGroupPermissions['*']['editmyoptions'] = false;
$wgGroupPermissions['*']['editmyprivateinfo'] = false;
$wgGroupPermissions['*']['editmywatchlist'] = false;
$wgGroupPermissions['*']['viewmyprivateinfo'] = false;
$wgGroupPermissions['*']['viewmywatchlist'] = false;
# Extensions & Other
$wgGroupPermissions['*']['writeapi'] = true;
$wgGroupPermissions['*']['purge'] = false;
$wgGroupPermissions['*']['abusefilter-log'] = false;
$wgGroupPermissions['*']['abusefilter-view'] = false;
$wgGroupPermissions['*']['showrealname'] = false;

## Users

# Reading
$wgGroupPermissions['user']['read'] = true;
# Editing
$wgGroupPermissions['user']['applychangetags'] = true;
$wgGroupPermissions['user']['createpage'] = true;
$wgGroupPermissions['user']['createtalk'] = false;
$wgGroupPermissions['user']['edit'] = true;
$wgGroupPermissions['user']['minoredit'] = true;
$wgGroupPermissions['user']['move'] = true;
$wgGroupPermissions['user']['move-categorypages'] = true;
$wgGroupPermissions['user']['move-rootuserpages'] = false;
$wgGroupPermissions['user']['move-subpages'] = true;
$wgGroupPermissions['user']['movefile'] = true;
$wgGroupPermissions['user']['reupload'] = true;
$wgGroupPermissions['user']['reupload-shared'] = true;
$wgGroupPermissions['user']['sendemail'] = false;
$wgGroupPermissions['user']['upload'] = true;
# Management
$wgGroupPermissions['user']['changetags'] = true;
$wgGroupPermissions['user']['editmyoptions'] = true;
$wgGroupPermissions['user']['editcontentmodel'] = true;
$wgGroupPermissions['user']['editmyusercss'] = false;
$wgGroupPermissions['user']['editmyuserjs'] = false;
$wgGroupPermissions['user']['editmyuserjson'] = false;
# Other
$wgGroupPermissions['user']['purge'] = false;
$wgGroupPermissions['user']['writeapi'] = true;

## Bots

# Inherit
$wgGroupPermissions['bot'] = $wgGroupPermissions['user'];
# Editing
$wgGroupPermissions['bot']['editsemiprotected'] = true;
# Administration
$wgGroupPermissions['bot']['autopatrol'] = true;
# Technical
$wgGroupPermissions['bot']['apihighlimits'] = true;
$wgGroupPermissions['bot']['autoconfirmed'] = true;
$wgGroupPermissions['bot']['bot'] = true;
$wgGroupPermissions['bot']['nominornewtalk'] = true;
$wgGroupPermissions['bot']['suppressredirect'] = true;

## Admins

$wgGroupPermissions['sysop']['*'] = true;
$wgGroupPermissions['sysop']['createaccount'] = true;
$wgGroupPermissions['sysop']['editmyoptions'] = true;
$wgGroupPermissions['sysop']['showrealname'] = true;

## Wiki Master

$wgGroupPermissions['wiki-master'] = $wgGroupPermissions['user'];
$wgGroupPermissions['wiki-master']['block'] = true;
$wgGroupPermissions['wiki-master']['createaccount'] = true;
$wgGroupPermissions['wiki-master']['delete'] = true;
$wgGroupPermissions['wiki-master']['deletedhistory'] = true;
$wgGroupPermissions['wiki-master']['deletedtext'] = true;
$wgGroupPermissions['wiki-master']['editinterface'] = true;
$wgGroupPermissions['wiki-master']['editprotected'] = true;
$wgGroupPermissions['wiki-master']['patrol'] = true;
$wgGroupPermissions['wiki-master']['protect'] = true;
$wgGroupPermissions['wiki-master']['rollback'] = true;
$wgGroupPermissions['wiki-master']['suppressredirect'] = true;
$wgGroupPermissions['wiki-master']['undelete'] = true;
$wgGroupPermissions['wiki-master']['showrealname'] = true;
