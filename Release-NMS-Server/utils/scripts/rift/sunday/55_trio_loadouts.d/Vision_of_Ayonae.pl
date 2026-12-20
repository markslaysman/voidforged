sub EVENT_ITEM {
	#:: Return unused items
	plugin::return_items(\%itemcount);
}

sub EVENT_SAY {
    if (!plugin::IsNMS()) {
        return;
    }
   
    my $remove_class_cost = 10000; # platinum
    my $reset_aa_cost = 5000; # platinum

    # Trio Loadouts GM-only until go-live (user 2026-12-17): set $TRIO_MIN_STATUS to 0 to open it.
    my $TRIO_MIN_STATUS = 100;
    my $trio_ok = ($status >= $TRIO_MIN_STATUS);

    # Trio Loadouts (2026-12-16): saved trios in the character bucket trio_saved ("13,11,..."); swaps are free.
    # The server does the swap (Client::SetClassesBitmask): prechecks, AAs stay owned per class, spells stay in
    # the book, gear is left worn for the Suitcase add-on (fixed line "Trio swap complete: WAR/CLR/RNG").
    if ($trio_ok && $text=~/trio loadouts/i) {
        TrioMenu();
        return;
    }

    if ($trio_ok && $text=~/^trio_save$/i) {
        my $bits = $client->GetClassesBitmask();
        my @saved = TrioSaved();
        my $max = quest::get_rule("Custom:TrioSwapMaxSaved") || 8;
        if (plugin::GetClassesCount($client) != 3) {
            plugin::YellowText("You must walk three paths before I can remember them as a trio.");
        } elsif (grep { $_ == $bits } @saved) {
            $client->TrioSaveGems();
            plugin::YellowText("I already remember " . $client->TrioClassString($bits) . ". Your memorized spells for it are updated.");
        } elsif (scalar(@saved) >= $max) {
            plugin::YellowText("I can remember only $max trios. Forget one first.");
        } else {
            push @saved, $bits;
            $client->SetBucket("trio_saved", join(",", @saved));
            $client->TrioSaveGems();
            plugin::YellowText("I will remember " . $client->TrioClassString($bits) . ", and the spells you hold ready for it.");
        }
        TrioMenu();
        return;
    }

    if ($trio_ok && $text=~/^trio_forget_(\d+)$/i) {
        my $bits = $1;
        my @saved = grep { $_ != $bits } TrioSaved();
        $client->SetBucket("trio_saved", join(",", @saved));
        plugin::YellowText("Forgotten: " . $client->TrioClassString($bits) . ". (Nothing about your character changed.)");
        TrioMenu();
        return;
    }

    if ($trio_ok && $text=~/^trio_swap_(\d+)$/i) {
        my $bits = $1;
        if (!grep { $_ == $bits } TrioSaved()) {
            plugin::YellowText("I do not remember that trio.");
            return;
        }
        if ($client->SetClassesBitmask($bits)) {
            # Free class AAs, titles and the skill floor for the new classes (also runs at the zone-in)
            plugin::CommonCharacterUpdate($client);
            plugin::NPCTell("Your threads are rewoven: " . $client->TrioClassString($bits) . ".");
        }
        return;
    }

    if ($text=~/hail/i) {   
        if (plugin::GetClassesCount($client) <= 1) {
            plugin::NPCTell("Ah, a blank slate arrives. Your singular existence beckons for direction. Do you wish to submit yourself to the [whims of blind fate]?");
        } else {
            plugin::NPCTell("You dare stand before me, tainted by the stench of your choices? Your free will has marred the purity of your destiny. I may yet [reforge your path], if you have the resolve." . ($trio_ok ? " Or would you walk one of your remembered [trio loadouts]?" : ""));
        }

        my $free_class_remove = ($client->GetBucket("free_remove_class_used") || 0);
        if (!$free_class_remove) {
            plugin::YellowText("You have a free class removal available. You will be given the option to use it by proceeding with the menu.");
        }

        my $free_aa_reset_used = ($client->GetBucket("free_aa_reset_used") || 0);
        if (!$free_aa_reset_used) {
            plugin::YellowText("You have a free AA Reset available. You will be given the option to use it by proceeding with the menu.");
        }

        return;
    }
    
    if ($text=~/blind fate/i) {
        if (plugin::GetClassesCount($client) == 1) {
            plugin::NPCTell("You will be put upon an irrevocable path, impossible to predict. Are you certain that you wish to do this?");
            plugin::YellowText("WARNING: If you [".quest::saylink('randomize_me_bitch', 1, 'continue')."], you will be assigned three random classes. This decision cannot be reversed.");
        } else {
            plugin::NPCTell("Mortal. You are unsuitable, your fate has already been tainted by your pathetic free will. Begone.");
        }
        return;
    }

    if ($text=~/randomize_me_bitch/i) {
        
        if (plugin::GetClassesCount($client) == 1) {
            my @all_classes = (1..16);
            
            # Store the client's original class
            my $original_class_id = 0;
            
            # Find the original class ID by checking each possible class
            for my $class_id (1..16) {
                if (plugin::HasClass($client, $class_id)) {
                    $original_class_id = $class_id;
                    last;
                }
            }
            
            # Add two random classes first
            my $classes_added = 0;
            while ($classes_added < 2) {
                my $random_class = $all_classes[int(rand(@all_classes))];
                
                # Make sure we don't add the original class or a class we already added
                if (!plugin::HasClass($client, $random_class)) {
                    plugin::AddClass($random_class, $client);
                    $classes_added++;
                }
            }
            
            # Now remove the original class
            plugin::RemoveClass($original_class_id, $client);
            
            # Add a third random class
            while (plugin::GetClassesCount($client) < 3) {
                my $random_class = $all_classes[int(rand(@all_classes))];
                
                # Make sure we don't add a class we already have
                if (!plugin::HasClass($client, $random_class)) {
                    plugin::AddClass($random_class, $client);
                }
            }
            
            my $full_class_name = plugin::GetPrettyClassString($client);
            
            plugin::WorldAnnounce("$name has cast themselves upon the whims of blind fate, choosing random classes ($full_class_name).");    
            plugin::NPCTell("Your fate is sealed, go and walk it.");
        } else {
            plugin::NPCTell("Mortal. You are unsuitable, your fate has already been tainted by your pathetic free will. Begone.");
        }
        return;
    }

    if ($text=~/free_reset_aa/i) {
        my $free_aa_reset_used = ($client->GetBucket("free_aa_reset_used") || 0);
        if (!$free_aa_reset_used) {
            plugin::YellowText("All of your AA have been refunded.");
            $client->SetBucket("free_aa_reset_used", 1);
            $client->ResetAA();
            plugin::CommonCharacterUpdate($client);
            $client->Save(1);
        }
    }

    if ($text=~/reforge your path/i) {
        if (plugin::GetClassesCount > 1) {
            my $classes_string = GetClassLinkString();

            plugin::NPCTell(
                "Ah, another mortal seeks the refinement of my divine craftsmanship. I am The Composer of Fate, "
            . "the weaver of destinies, the architect of paths untold. Your fragile existence is but a thread in the grand tapestry I design.\n\n"
            . "I could sever one of your threads of fate, $classes_string, granting you the rare privilege of choosing another.\n\n"
            . "Or perhaps you would prefer me to ["
            . quest::saylink("reset_aa", 1, "restore and reallocate your alternate advancement abilities")
            . "], allowing you to reclaim and reshape their power?\n\n"
            . ($trio_ok ? "I also remember the trios you have walked: ["
            . quest::saylink("trio loadouts", 1, "trio loadouts")
            . "], free to take up again.\n\n" : "")
            . "Should you desire, I may even grant you the opportunity to ["
            . quest::saylink("adjust_level", 1, "adjust your level")
            . "]. This will allow you to ascend or descend to a level of your choice, for a cost of 500 platinum pieces per level adjusted."
            );
        }
    }

    if ($text=~/adjust_level/i) {
        my $stored_level = $client->GetBucket("MaxLevelAchieved") || 0;

        # Update stored level if the current level exceeds it
        if ($client->GetLevel() > $stored_level) {
            $stored_level = $client->GetLevel();
            $client->SetBucket("MaxLevelAchieved", $stored_level);
        }

        my $current_level = $client->GetLevel();
        my @level_options;

        # Generate level options excluding the player's current level
        for (my $level = 5; $level <= $stored_level; $level += 5) {
            next if $level == $current_level;
            push @level_options, "[" . quest::saylink("set_level_$level", 1, "Level $level") . "]";
        }

        my $options_string = join(", ", @level_options);
        plugin::NPCTell(
            "To alter your standing within the tapestry of fate will cost you 500 platinum pieces per level changed. "
        . "Behold, the paths I may open to you: $options_string. "
        . "Choose with care, for destiny is not to be tampered with lightly."
        );
    }

    if ($text=~/set_level_(\d+)/i) {
        my $desired_level = $1;
        my $stored_level = $client->GetBucket("MaxLevelAchieved") || 0;

        if ($desired_level > 0 && $desired_level <= $stored_level) {
            my $current_level = $client->GetLevel();
            my $level_difference = abs($current_level - $desired_level);
            my $cost_in_platinum = $level_difference * 500;

            # Display YellowText confirmation for level change
            if ($level_difference == 0) {
                plugin::YellowText(
                    "You have selected your current level ($current_level). No changes are required, and no cost will be incurred."
                );
            } else {
                plugin::YellowText(
                    "Changing your level to $desired_level will cost $cost_in_platinum platinum pieces. "
                . "Would you like to ["
                . quest::saylink("confirm_level_change_$desired_level", 1, "confirm this adjustment")
                . "]?"
                );
            }
        } else {
            plugin::NPCTell(
                "Such a request is beyond my notice. Choose a valid level from the paths I have deemed acceptable."
            );
        }
    }

    if ($text=~/confirm_level_change_(\d+)/i) {
        my $desired_level = $1;
        my $stored_level = $client->GetBucket("MaxLevelAchieved") || 0;

        if ($desired_level > 0 && $desired_level <= $stored_level) {
            my $current_level = $client->GetLevel();
            my $level_difference = abs($current_level - $desired_level);
            my $cost_in_copper = $level_difference * 500 * 1000; # Convert platinum to copper (1 platinum = 1000 copper)
            my $cost_in_platinum = $level_difference * 500;

            if ($level_difference == 0) {
                plugin::NPCTell(
                    "You remain at Level $current_level. No changes were made, and no cost was incurred. "
                . "Seek me again if you truly wish to adjust your path."
                );
            } elsif ($client->TakeMoneyFromPP($cost_in_copper, 1)) {
                plugin::YellowText("You spent $cost_in_platinum platinum pieces.");
                $client->SetLevel($desired_level,1);
                plugin::NPCTell(
                    "Your level has been adjusted to $desired_level for a cost of $cost_in_platinum platinum pieces. "
                . "Walk this new path wisely, for my patience with mortals is not infinite."
                );

                if ($desired_level < $current_level) {
                    $client->UnmemSpellAll(1);
                    $client->BuffFadeAll();
                }
            } else {
                plugin::NPCTell(
                    "Your resources are insufficient for such an adjustment. You require $cost_in_platinum platinum pieces "
                . "to proceed. Do not waste my time with your inadequacies."
                );
            }
        } else {
            plugin::NPCTell(
                "Such a request is beyond my notice. Choose a valid level from the paths I have deemed acceptable."
            );
        }
    }

    if ($text eq 'reset_aa') {
        my $free_aa_reset_used = ($client->GetBucket("free_aa_reset_used") || 0);
        if (!$free_aa_reset_used) {
            plugin::YellowText("You have a free AA Reset available. Would you like to [".quest::saylink("free_reset_aa", 1, "use it")."]?");
        }
       
        if (plugin::HasPlatinum($client, $reset_aa_cost)) {
                plugin::YellowText("It will cost $reset_aa_cost platinum in order to reset your AA. Would you like to ["
                                .quest::saylink("confirm_reset_aa", 1, "Proceed")."]?");
        
        } else {
                plugin::YellowText("It costs $reset_aa_cost platinum in order to reset your AA.");
        }  
    }

    if ($text eq 'confirm_reset_aa') {        
        if (plugin::SpendPlatinum($client, $reset_aa_cost)) {
            plugin::YellowText("All of your AA have been refunded.");
            $client->ResetAA();
            plugin::CommonCharacterUpdate($client);
            $client->Save(1);                
        }
    }

    if ($text =~ /^del_class_(\d+)$/i) {
        my $class_id = $1;

        my $free_class_remove = ($client->GetBucket("free_remove_class_used") || 0);
        if (!$free_class_remove) {
            plugin::YellowText("You have a free class removal available. Would you like to [".quest::saylink("free_$class_id", 1, "use it")."]? This will bypass the cost.");
        }

        if (plugin::HasClass($client, $class_id)) {
            if (plugin::HasPlatinum($client, $remove_class_cost)) {
                 plugin::YellowText("It will cost $remove_class_cost platinum in order to remove a class. Would you like to [".quest::saylink("proceed_$class_id", 1, "Proceed")."]?");
            
            } else {
                 plugin::YellowText("It costs $remove_class_cost platinum in order to remove a class.");
            }           
        }
    }

    if ($text =~ /^proceed_(\d+)$/i) {
        #return;
        my $class_id = $1; 

        # No cooldown on class removal (2026-11-24); the platinum cost stays
        if (plugin::HasClass($client, $class_id)) {
            if (plugin::SpendPlatinum($client, $remove_class_cost)) {
                plugin::RemoveClass($class_id, $client);
            }
        }
    }

    if ($text =~ /^free_(\d+)$/i) {
        #return;
        my $class_id = $1; 
        my $free_class_remove = ($client->GetBucket("free_remove_class_used") || 0);
        if (!$free_class_remove && plugin::HasClass($client, $class_id)) {
            plugin::RemoveClass($class_id, $client);
            $client->SetBucket("free_remove_class_used", 1);            
        }
    }   

    if ($text =~ /unmem/i) {
        for ($i = 0; $i < 12; $i++) {
            $client->UnmemSpell($i, 1);
        }
    }
}

sub GetClassLinkString {
    my $client = shift || plugin::val('$client');  # Ensure $client is available
    my %class_map = plugin::GetClassMap();  # Get the full class map
    my $class_bits = $client->GetClassesBitmask();  # Retrieve the class bits for the client

    my @client_classes;

    # Iterate through class IDs to check which classes the client has
    foreach my $class_id (sort { $a <=> $b } keys %class_map) {
        if ($class_bits & (1 << ($class_id - 1))) {
            push @client_classes, "[".quest::saylink("del_class_$class_id", 1, $class_map{$class_id})."]";
        }
    }

    # Join the client's class names, using ", " and " or " appropriately
    my $pretty_class_string;
    if (@client_classes > 1) {
        $pretty_class_string = join(', ', @client_classes[0..$#client_classes-1]) . ' or ' . $client_classes[-1];
    } else {
        $pretty_class_string = $client_classes[0];  # Only one class
    }

    return $pretty_class_string;
}

sub TrioSaved {
    my $client = plugin::val('$client');
    my $raw = $client->GetBucket("trio_saved") || "";
    return grep { /^\d+$/ && $_ > 0 } split(/,/, $raw);
}

sub TrioMenu {
    my $client = plugin::val('$client');
    my $current = $client->GetClassesBitmask();
    my @saved = TrioSaved();
    my $max = quest::get_rule("Custom:TrioSwapMaxSaved") || 8;
    plugin::NPCTell("These are the trios I remember for you (" . scalar(@saved) . "/$max). A swap costs nothing, keeps every ability you ever bought, and leaves your gear for you to change.");
    foreach my $bits (@saved) {
        my $name = $client->TrioClassString($bits);
        if ($bits == $current) {
            plugin::YellowText("$name (current) [" . quest::saylink("trio_forget_$bits", 1, "forget") . "]");
        } else {
            plugin::YellowText("$name [" . quest::saylink("trio_swap_$bits", 1, "swap") . "] [" . quest::saylink("trio_forget_$bits", 1, "forget") . "]");
        }
    }
    if (plugin::GetClassesCount($client) == 3 && !grep { $_ == $current } @saved) {
        plugin::YellowText("[" . quest::saylink("trio_save", 1, "save current trio") . "] (" . $client->TrioClassString($current) . ")");
    }
}
