fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'spider_ride'
description 'Spider Ride - e-scooter rental docks with in-game configurator (Qbox)'
version '1.5.0'

shared_scripts {
    '@ox_lib/init.lua',
    'config.lua',
    'shared/settings.lua',
}

client_scripts {
    'client/main.lua',
    'client/tablet.lua',
    'client/admin.lua',
}

server_scripts {
    'server/main.lua',
}

files {
    'data/vehicles.meta',
    'data/handling.meta',
    'data/carvariations.meta',
}

data_file 'HANDLING_FILE'           'data/handling.meta'
data_file 'VEHICLE_METADATA_FILE'   'data/vehicles.meta'
data_file 'VEHICLE_VARIATION_FILE'  'data/carvariations.meta'
data_file 'DLC_ITYP_REQUEST'        'stream/spider_ride.ytyp'

dependencies {
    'ox_lib',
    'ox_target',
    'qbx_core',
}
