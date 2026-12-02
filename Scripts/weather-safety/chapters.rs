pub struct Chapter {
    pub id: &'static str,
    pub title: &'static str,
    pub sources: &'static [&'static str],
    pub sections: &'static [(&'static str, &'static str)],
}

pub const CHAPTERS: &[Chapter] = &[
    Chapter {
        id: "tsunami",
        title: "Tsunami evacuation and return",
        sources: &[
            "https://www.weather.gov/safety/tsunami-before",
            "https://www.weather.gov/safety/tsunami-during",
            "https://www.weather.gov/safety/tsunami-after",
        ],
        sections: &[
            ("Prepare an evacuation route",
             "If you live or travel near the ocean, check the local tsunami evacuation map before a disruption. Learn which areas are exposed, where higher ground or inland assembly areas are located, and how to reach them by foot. Practice an alternate route and arrange assistance for anyone who needs it."),
            ("Treat natural signs as an immediate warning",
             "Near the coast, long or strong shaking, a sudden rise or drop in the sea, or an unusual ocean roar can mean a tsunami is close. Protect yourself during shaking. As soon as it is safe to move, head inland or uphill, following local evacuation signs. Leave promptly even if your phone has received no alert. Keep away from beaches, river mouths, harbors, and damaged bridges."),
            ("Stay away until officials give clearance",
             "A tsunami arrives in a series of waves, so receding water is no signal to return. Remain outside the hazard area until local authorities say it is safe. Watch for floodwater, unstable structures, gas leaks, and downed power lines."),
        ],
    },
    Chapter {
        id: "flood",
        title: "Flood and flash flood safety",
        sources: &[
            "https://www.weather.gov/safety/flood-before",
            "https://www.weather.gov/safety/flood-during",
            "https://www.weather.gov/safety/flood-after",
        ],
        sections: &[
            ("Identify higher ground",
             "Learn your flood risk and select a way to reach higher ground away from low crossings, stream channels, and underpasses. Leave early when instructed, particularly at night, when flooded roads are difficult to see."),
            ("Avoid water over roads and paths",
             "Move away from rising water and follow evacuation orders. Never walk, swim, or drive through floodwater. A flooded road can conceal a missing roadbed or a washed-out bridge. Turn around at flooded crossings and barricades. If you are trapped, get to higher ground and call emergency services if available."),
            ("Return carefully",
             "Wait for local clearance before re-entering flooded neighborhoods. Keep clear of submerged wiring and damaged utility equipment. Follow current directions from your water utility or public health agency before using tap water. Stay out of damaged buildings until authorities or qualified professionals say they are safe."),
        ],
    },
    Chapter {
        id: "power-recovery",
        title: "Power outage and storm recovery",
        sources: &[
            "https://www.weather.gov/safety/hurricane-after",
            "https://www.cdc.gov/natural-disasters/psa-toolkit/use-a-generator-safely.html",
        ],
        sections: &[
            ("Avoid carbon monoxide",
             "During a failure of the power grid, run portable generators outdoors at least 20 feet from every door, window, or vent. A garage or partially enclosed space is unsafe even with the door open. Follow the equipment instructions and keep a working battery-backed carbon monoxide alarm. If an alarm sounds or you suspect poisoning, get outside and seek emergency help."),
            ("Avoid damaged infrastructure",
             "Stay clear of fallen power lines and anything touching them. Keep off washed-out bridges and roads and avoid entering unstable structures. Leave immediately if you smell gas. Call the utility or emergency services from a safe location. Use a battery flashlight for lighting."),
            ("Follow local decisions",
             "Use a battery-powered radio for evacuation and recovery notices if internet and phone service are out. Return only when instructed. A general safety guide cannot tell you whether a particular road, bridge, building, or water supply is safe."),
        ],
    },
    Chapter {
        id: "weather-radio",
        title: "Using a NOAA weather band radio",
        sources: &[
            "https://www.weather.gov/dsb/nwr",
            "https://www.weather.gov/nwr/usingsame",
            "https://www.weather.gov/dsb/counties",
        ],
        sections: &[
            ("Find a frequency",
             "Use a weather band receiver with fresh batteries or another independent power supply. Normal FM broadcast radios cannot tune the weather band. Search this book for your county and state to find reference transmitter details, or scan the seven standard frequencies in MHz: 162.400, 162.425, 162.450, 162.475, 162.500, 162.525 and 162.550. Test reception where you will use the radio."),
            ("Choose a station and optional county alert code",
             "Terrain, distance, receiver location and a transmitter outage can affect reception. Choose a station you can hear that broadcasts alerts for your area. A receiver with Specific Area Message Encoding (SAME) can filter alerts using six-digit location codes. Preserve leading zeros when entering a code. If the listing includes partial county codes, follow the publisher and the radio manual to select codes that cover your location."),
            ("Know what an offline directory shows",
             "This directory is a dated station coverage reference. It shows listed frequencies and coverage notes. Confirm local coverage while connected and keep a second way to receive warnings. The station may be off the air during a disaster."),
        ],
    },
    Chapter {
        id: "wireless-alerts",
        title: "Wireless Emergency Alerts on a phone",
        sources: &["https://www.weather.gov/wrn/wea"],
        sections: &[
            ("Before service is disrupted",
             "Wireless Emergency Alerts use participating mobile networks to reach compatible phones in the targeted area. Review your phone’s emergency alert settings before you need them and keep the phone charged. If you receive an alert, read the location and directions, then act on the instructions from the issuing authority."),
            ("Plan another way to get alerts",
             "A phone can miss an alert when out of service or when the network cannot deliver it. Keep another way to get warnings, such as battery-powered weather radio or local broadcast radio. Act on natural danger signs and evacuation instructions immediately."),
        ],
    },
    Chapter {
        id: "tornado",
        title: "Tornado shelter",
        sources: &["https://www.weather.gov/safety/tornado-during"],
        sections: &[
            ("Find shelter quickly",
             "Move to a designated storm shelter, basement, or small interior room on the lowest floor of a sturdy building. Keep away from windows and put as many walls as possible between you and the outside. Protect your head and neck from debris."),
            ("Have a shelter plan",
             "If you live in a mobile or manufactured home, arrange to reach a substantial shelter before a warning. Ask workplaces and schools where their designated shelters are. When away from home, seek a sturdy shelter early and follow local emergency directions."),
        ],
    },
    Chapter {
        id: "lightning",
        title: "Lightning and outdoor shelter",
        sources: &["https://www.weather.gov/safety/lightning-outdoors"],
        sections: &[
            ("Leave exposed areas",
             "If you hear thunder, stop outdoor activity and enter a substantial building or a closed hard-topped vehicle. A picnic shelter, open garage, tent, or lone tree provides poor protection. Leave water, open fields, high terrain, and exposed ridges."),
            ("Wait before going back out",
             "Remain in safe shelter for at least 30 minutes after the last thunder. Plan outdoor work and travel so you can reach a safe building in time."),
        ],
    },
    Chapter {
        id: "heat",
        title: "Extreme heat",
        sources: &["https://www.weather.gov/safety/heat-during"],
        sections: &[
            ("Stay cool during a heat wave",
             "Move strenuous activity to cooler hours. Drink water regularly, take breaks in shade or cooled spaces, and check on people who may have trouble keeping cool. Never leave children or animals in a parked vehicle. If your home cannot be kept cool during an outage, locate an air-conditioned public place or an open local cooling center."),
            ("Recognize an emergency",
             "Confusion, fainting or other severe symptoms during heat exposure can indicate a life-threatening emergency. Call emergency services and begin cooling the person while waiting for help."),
        ],
    },
    Chapter {
        id: "cold",
        title: "Extreme cold and winter storms",
        sources: &[
            "https://www.weather.gov/safety/cold-during",
            "https://www.weather.gov/safety/winter-during",
        ],
        sections: &[
            ("Reduce exposure",
             "Avoid unnecessary travel during a winter storm. Wear dry layers and cover exposed skin when outside. Make a plan for a heated place you can reach if your home loses power, including transport for anyone who needs help."),
            ("Stay safe if stranded",
             "If stranded in a vehicle, stay with it unless its location is unsafe. Contact emergency services if possible and make yourself visible. If using the engine briefly for warmth, keep the exhaust outlet clear of snow and crack a window to reduce carbon monoxide risk. Follow local rescue instructions."),
        ],
    },
];
