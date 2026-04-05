package main

import (
	"fmt"

	compute "github.com/pulumi/pulumi-azure-native-sdk/compute/v2"
	devtestlab "github.com/pulumi/pulumi-azure-native-sdk/devtestlab/v2"
	network "github.com/pulumi/pulumi-azure-native-sdk/network/v2"
	resources "github.com/pulumi/pulumi-azure-native-sdk/resources/v2"
	"github.com/pulumi/pulumi/sdk/v3/go/pulumi"
	"github.com/pulumi/pulumi/sdk/v3/go/pulumi/config"
)

func main() {
	pulumi.Run(func(ctx *pulumi.Context) error {
		cfg := config.New(ctx, "sol-sandbox")
		sshPubKey := cfg.Require("sshPublicKey")

		vmSize := cfg.Get("vmSize")
		if vmSize == "" {
			vmSize = "Standard_D4s_v5" // 4 vCPU, 16GB — supports nested virt
		}
		diskGB := cfg.GetInt("diskGB")
		if diskGB == 0 {
			diskGB = 128 // OS + rootfs images + snapshots
		}
		dataDiskGB := cfg.GetInt("dataDiskGB")
		if dataDiskGB == 0 {
			dataDiskGB = 256 // workspace volumes (100GB each + headroom)
		}

		stackName := ctx.Stack()

		// Resource group
		rgName := fmt.Sprintf("sol-sandbox-%s", stackName)
		rg, err := resources.NewResourceGroup(ctx, rgName, &resources.ResourceGroupArgs{
			ResourceGroupName: pulumi.String(rgName),
		})
		if err != nil {
			return err
		}

		// Virtual network
		vnet, err := network.NewVirtualNetwork(ctx, "sol-vnet", &network.VirtualNetworkArgs{
			ResourceGroupName:  rg.Name,
			VirtualNetworkName: pulumi.String("sol-vnet"),
			AddressSpace: &network.AddressSpaceArgs{
				AddressPrefixes: pulumi.StringArray{pulumi.String("10.1.0.0/16")},
			},
			Subnets: network.SubnetTypeArray{
				&network.SubnetTypeArgs{
					Name:          pulumi.String("sol-subnet"),
					AddressPrefix: pulumi.String("10.1.0.0/24"),
				},
			},
		})
		if err != nil {
			return err
		}

		subnetID := vnet.Subnets.Index(pulumi.Int(0)).Id()

		// NSG — SSH only
		nsg, err := network.NewNetworkSecurityGroup(ctx, "sol-nsg", &network.NetworkSecurityGroupArgs{
			ResourceGroupName:        rg.Name,
			NetworkSecurityGroupName: pulumi.String("sol-nsg"),
			SecurityRules: network.SecurityRuleTypeArray{
				&network.SecurityRuleTypeArgs{
					Name:                     pulumi.String("AllowSSH"),
					Priority:                 pulumi.Int(100),
					Access:                   pulumi.String("Allow"),
					Direction:                pulumi.String("Inbound"),
					Protocol:                 pulumi.String("Tcp"),
					SourceAddressPrefix:      pulumi.String("*"),
					SourcePortRange:          pulumi.String("*"),
					DestinationAddressPrefix: pulumi.String("*"),
					DestinationPortRange:     pulumi.String("22"),
				},
			},
		})
		if err != nil {
			return err
		}

		sshConfig := &compute.SshConfigurationArgs{
			PublicKeys: compute.SshPublicKeyTypeArray{
				&compute.SshPublicKeyTypeArgs{
					Path:    pulumi.String("/home/sol/.ssh/authorized_keys"),
					KeyData: pulumi.String(sshPubKey),
				},
			},
		}

		// Schedule config
		autoShutdown := cfg.Get("autoShutdownTime")
		scheduleTimezone := cfg.Get("scheduleTimezone")
		if scheduleTimezone == "" {
			scheduleTimezone = "E. South America Standard Time"
		}

		type vmInfo struct {
			Name string
			ID   pulumi.IDOutput
		}
		var allVMs []vmInfo

		// Helper: create VM with public IP + data disk
		createVM := func(name string) (pulumi.StringOutput, error) {
			pip, err := network.NewPublicIPAddress(ctx, name+"-pip", &network.PublicIPAddressArgs{
				ResourceGroupName:        rg.Name,
				PublicIpAddressName:      pulumi.String(name + "-pip"),
				PublicIPAllocationMethod: pulumi.String("Static"),
				Sku: &network.PublicIPAddressSkuArgs{
					Name: pulumi.String("Standard"),
				},
			})
			if err != nil {
				return pulumi.StringOutput{}, err
			}

			nic, err := network.NewNetworkInterface(ctx, name+"-nic", &network.NetworkInterfaceArgs{
				ResourceGroupName:    rg.Name,
				NetworkInterfaceName: pulumi.String(name + "-nic"),
				IpConfigurations: network.NetworkInterfaceIPConfigurationArray{
					&network.NetworkInterfaceIPConfigurationArgs{
						Name:                      pulumi.String("primary"),
						PrivateIPAllocationMethod: pulumi.String("Dynamic"),
						Subnet: &network.SubnetTypeArgs{
							Id: subnetID,
						},
						PublicIPAddress: &network.PublicIPAddressTypeArgs{
							Id: pip.ID(),
						},
					},
				},
				NetworkSecurityGroup: &network.NetworkSecurityGroupTypeArgs{
					Id: nsg.ID(),
				},
			})
			if err != nil {
				return pulumi.StringOutput{}, err
			}

			vm, err := compute.NewVirtualMachine(ctx, name, &compute.VirtualMachineArgs{
				ResourceGroupName: rg.Name,
				VmName:            pulumi.String(name),
				NetworkProfile: &compute.NetworkProfileArgs{
					NetworkInterfaces: compute.NetworkInterfaceReferenceArray{
						&compute.NetworkInterfaceReferenceArgs{
							Id:      nic.ID(),
							Primary: pulumi.Bool(true),
						},
					},
				},
				OsProfile: &compute.OSProfileArgs{
					ComputerName:  pulumi.String(name),
					AdminUsername: pulumi.String("sol"),
					LinuxConfiguration: &compute.LinuxConfigurationArgs{
						DisablePasswordAuthentication: pulumi.Bool(true),
						Ssh:                           sshConfig,
					},
				},
				StorageProfile: &compute.StorageProfileArgs{
					ImageReference: &compute.ImageReferenceArgs{
						Publisher: pulumi.String("Canonical"),
						Offer:    pulumi.String("ubuntu-24_04-lts"),
						Sku:      pulumi.String("server"),
						Version:  pulumi.String("latest"),
					},
					OsDisk: &compute.OSDiskArgs{
						CreateOption: pulumi.String("FromImage"),
						DiskSizeGB:   pulumi.Int(diskGB),
						ManagedDisk: &compute.ManagedDiskParametersArgs{
							StorageAccountType: pulumi.String("Premium_LRS"),
						},
					},
					DataDisks: compute.DataDiskArray{
						&compute.DataDiskArgs{
							Lun:          pulumi.Int(0),
							DiskSizeGB:   pulumi.Int(dataDiskGB),
							CreateOption: pulumi.String("Empty"),
							ManagedDisk: &compute.ManagedDiskParametersArgs{
								StorageAccountType: pulumi.String("Premium_LRS"),
							},
						},
					},
				},
				HardwareProfile: &compute.HardwareProfileArgs{
					VmSize: pulumi.String(vmSize),
				},
			})
			if err != nil {
				return pulumi.StringOutput{}, err
			}

			allVMs = append(allVMs, vmInfo{Name: name, ID: vm.ID()})
			return pip.IpAddress.Elem(), nil
		}

		// Two sandbox VMs
		instances := []string{"sol-sandbox-001", "sol-sandbox-002"}
		ips := make([]pulumi.StringOutput, len(instances))
		for i, name := range instances {
			ip, err := createVM(name)
			if err != nil {
				return err
			}
			ips[i] = ip
			ctx.Export(fmt.Sprintf("%sIP", name), ip)
		}

		// Auto-shutdown
		if autoShutdown != "" {
			for _, vm := range allVMs {
				scheduleName := fmt.Sprintf("shutdown-computevm-%s", vm.Name)
				_, err := devtestlab.NewGlobalSchedule(ctx, vm.Name+"-shutdown", &devtestlab.GlobalScheduleArgs{
					ResourceGroupName: rg.Name,
					Name:              pulumi.String(scheduleName),
					Location:          rg.Location,
					Status:            pulumi.String("Enabled"),
					TaskType:          pulumi.String("ComputeVmShutdownTask"),
					DailyRecurrence: &devtestlab.DayDetailsArgs{
						Time: pulumi.String(autoShutdown),
					},
					TimeZoneId:       pulumi.String(scheduleTimezone),
					TargetResourceId: vm.ID.ToStringOutput(),
					NotificationSettings: &devtestlab.NotificationSettingsArgs{
						Status: pulumi.String("Disabled"),
					},
				})
				if err != nil {
					return err
				}
			}
		}

		// SSH config output
		ctx.Export("sshUser", pulumi.String("sol"))
		ctx.Export("sshCommand1", pulumi.Sprintf("ssh sol@%s", ips[0]))
		ctx.Export("sshCommand2", pulumi.Sprintf("ssh sol@%s", ips[1]))

		return nil
	})
}
