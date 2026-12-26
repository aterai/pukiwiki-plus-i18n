<?php

function plugin_en_convert(): string
{
    global $vars, $defaultpage;
    $args = func_get_args();
    $tmp = array_pop($args);
    $str = preg_replace('/&(#\d{2,4}|[a-zA-Z]+);/i', '&$1;', htmlspecialchars($tmp));
    return '<!--\n' . $str . '\n-->';
}
