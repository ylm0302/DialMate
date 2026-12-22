#pragma once

#import "AxsDialMatePrivate.h"

FOUNDATION_EXPORT CNKCallParticipantLabelDescriptor *axs_dialmate_locationDescriptor(
    CNKCallParticipantLabelDescriptor *descriptor, TUCall *call);
FOUNDATION_EXPORT CNKCallParticipantLabelDescriptor *axs_dialmate_locationDescriptorForBanner(
    CNKCallParticipantLabelDescriptor *descriptor, TUCall *call, BOOL isBanner);
